import logging
from typing import Any, Literal

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    Header,
    HTTPException,
    UploadFile,
    status,
)
from pydantic import BaseModel

from app.core.auth import verify_user
from app.core.config import settings
from app.services import orchestrator_service, transcript_cache_service
from app.services.deepgram_service import DiarizationError
from app.services.refiner_service import RefinementError
from app.services.whisper_service import TranscriptionError

logger = logging.getLogger(__name__)
router = APIRouter(tags=["transcribe"])

# ISO-639-1 codes Whisper / Deepgram support that we surface in the UI.
# Anything outside this set is rejected so we don't silently accept typos.
_SUPPORTED_LANGUAGES: frozenset[str] = frozenset({"en", "ar", "fr", "es"})

_VALID_MODES: frozenset[str] = frozenset({"single", "diarized"})


class Segment(BaseModel):
    speaker_id: int
    speaker_label: str
    text: str
    start: float
    end: float


class TranscribeResponse(BaseModel):
    """Structured response. The `text` field is always populated, so older
    Flutter clients that read `decoded["text"]` continue to work unchanged
    in both modes. New fields default to None / "single" / False so
    legacy single-mode behavior is byte-compatible.
    """

    text: str
    mode: Literal["single", "diarized"] = "single"
    segments: list[Segment] | None = None
    speaker_count: int | None = None
    diarization_used: bool = False
    fallback_reason: str | None = None
    provider: str = "openai"
    model_version: str = "whisper-1"


@router.post("/transcribe", response_model=TranscribeResponse)
async def transcribe(
    file: UploadFile = File(...),
    language: str | None = Form(default=None),
    mode: str = Form(default="single"),
    user_id: str = Depends(verify_user),
    authorization: str = Header(..., alias="Authorization"),
) -> TranscribeResponse:
    content_type = (file.content_type or "").lower()
    if not content_type.startswith("audio/"):
        logger.info("rejecting upload with content_type=%r", content_type)
        raise HTTPException(
            status_code=status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            detail=f"Expected audio/* content type, got '{content_type or 'unknown'}'.",
        )

    max_bytes = settings.MAX_UPLOAD_MB * 1024 * 1024
    if file.size is not None and file.size > max_bytes:
        logger.info("rejecting upload size=%d > limit=%d", file.size, max_bytes)
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail=f"File exceeds the {settings.MAX_UPLOAD_MB} MB limit.",
        )

    # Validate mode (default "single" preserves all existing client behavior).
    normalized_mode = (mode or "single").lower()
    if normalized_mode not in _VALID_MODES:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Unsupported mode '{mode}'. Allowed: {sorted(_VALID_MODES)}.",
        )

    # Normalize the language hint — empty string / "auto" means "let the
    # provider auto-detect" (preserving the legacy single-mode behavior).
    normalized_language: str | None = None
    if language and language.lower() not in {"", "auto"}:
        candidate = language.lower()
        if candidate not in _SUPPORTED_LANGUAGES:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=(
                    f"Unsupported language '{language}'. "
                    f"Allowed: {sorted(_SUPPORTED_LANGUAGES)}."
                ),
            )
        normalized_language = candidate

    logger.info(
        "transcribe request filename=%r content_type=%r size=%s lang=%s mode=%s",
        file.filename,
        content_type,
        file.size,
        normalized_language or "auto",
        normalized_mode,
    )

    # Read bytes once. Used for SHA-1 (cache key) and, in diarized mode,
    # passed straight through to Deepgram so we don't re-read.
    audio_bytes = await file.read()
    if not audio_bytes:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Uploaded audio file is empty.",
        )
    audio_hash = transcript_cache_service.audio_sha1(audio_bytes)
    jwt_token = (
        authorization[len("Bearer ") :] if authorization.startswith("Bearer ") else ""
    )

    # ---- Cache lookup -----------------------------------------------------
    if normalized_mode == "single":
        # EXISTING path — same lookup signature, same RLS behavior.
        cached = await transcript_cache_service.get_cached(audio_hash, jwt=jwt_token)
        if cached is not None:
            logger.info(
                "transcribe cache hit user=%s sha1=%s mode=single chars=%d",
                user_id,
                audio_hash,
                len(cached),
            )
            return TranscribeResponse(text=cached)
    else:
        # Mode A — composite key (sha1 + mode + lang + provider + model).
        diarized_key = transcript_cache_service.compose_cache_key(
            audio_sha1_hex=audio_hash,
            mode="diarized",
            language=normalized_language,
            provider="deepgram",
            model_version=settings.DEEPGRAM_MODEL,
        )
        cached_d = await transcript_cache_service.get_cached_diarized(
            diarized_key, jwt=jwt_token
        )
        if cached_d is not None:
            logger.info(
                "transcribe cache hit user=%s sha1=%s mode=diarized speakers=%d",
                user_id,
                audio_hash,
                cached_d.speaker_count,
            )
            return TranscribeResponse(
                text=cached_d.text,
                mode="diarized",
                segments=[Segment(**s) for s in cached_d.segments],
                speaker_count=cached_d.speaker_count,
                diarization_used=True,
                fallback_reason=None,
                provider=cached_d.provider,
                model_version=cached_d.model_version,
            )

    # ---- Cache miss → run pipeline ----------------------------------------
    await file.seek(0)

    try:
        result = await orchestrator_service.process_audio(
            file,
            language=normalized_language,
            mode=normalized_mode,
            audio_bytes=audio_bytes,
            content_type=content_type or "audio/wav",
        )
    except TranscriptionError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Transcription failed: {exc}",
        ) from exc
    except RefinementError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Formatting failed: {exc}",
        ) from exc
    except DiarizationError as exc:
        # Only config errors reach here — transient errors are caught inside
        # the orchestrator and produce a graceful Mode B fallback result.
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Diarization configuration error: {exc}",
        ) from exc

    # ---- Cache write ------------------------------------------------------
    if result.mode == "diarized" and result.diarization_used and result.segments:
        # True Mode A success — cache under the composite key.
        diarized_key = transcript_cache_service.compose_cache_key(
            audio_sha1_hex=audio_hash,
            mode="diarized",
            language=normalized_language,
            provider=result.provider,
            model_version=result.model_version,
        )
        await transcript_cache_service.put_cached_diarized(
            diarized_key,
            audio_sha1_hex=audio_hash,
            text=result.text,
            segments=transcript_cache_service.segments_to_jsonable(result.segments),
            speaker_count=result.speaker_count or 0,
            user_id=user_id,
            provider=result.provider,
            model_version=result.model_version,
            jwt=jwt_token,
        )
    else:
        # Either Mode B success OR Mode A graceful fallback (Deepgram
        # unavailable / low confidence). Both cache under the Mode B key
        # because the produced text is a valid Mode B result for that
        # audio. This is the anti-poisoning rule from the plan.
        await transcript_cache_service.put_cached(
            audio_hash,
            result.text,
            user_id=user_id,
            # `refined` is True iff the Mode B path actually ran and
            # produced ≥200 chars (the existing refiner short-circuit).
            # We approximate the same way to keep the row shape compatible.
            refined=(result.mode == "single" and len(result.text) >= 200),
            jwt=jwt_token,
        )

    # ---- Build response ---------------------------------------------------
    return TranscribeResponse(
        text=result.text,
        mode=result.mode,  # type: ignore[arg-type]  # Literal narrowed by orchestrator
        segments=(
            [Segment(**_segment_to_dict(s)) for s in result.segments]
            if result.segments
            else None
        ),
        speaker_count=result.speaker_count,
        diarization_used=result.diarization_used,
        fallback_reason=result.fallback_reason,
        provider=result.provider,
        model_version=result.model_version,
    )


def _segment_to_dict(seg: Any) -> dict[str, Any]:
    """Coerce TypedDict / dataclass / dict into the kwargs shape that
    `Segment(**...)` expects. TypedDicts at runtime are plain dicts."""
    if isinstance(seg, dict):
        return seg
    return seg.__dict__  # dataclass fallback
