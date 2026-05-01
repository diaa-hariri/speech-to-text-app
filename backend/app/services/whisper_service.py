import logging
from time import perf_counter

from fastapi import UploadFile
from openai import APITimeoutError, AsyncOpenAI, OpenAIError

from app.core.config import settings

logger = logging.getLogger(__name__)


class TranscriptionError(Exception):
    """Raised when the upstream Whisper call fails."""


_client: AsyncOpenAI | None = None


def _get_client() -> AsyncOpenAI:
    global _client
    if _client is None:
        if not settings.OPENAI_API_KEY:
            raise TranscriptionError("OPENAI_API_KEY is not configured")
        _client = AsyncOpenAI(
            api_key=settings.OPENAI_API_KEY,
            timeout=settings.OPENAI_TIMEOUT_SECONDS,
        )
    return _client


# Short neutral primer phrase per language. Whisper uses `prompt` as a hint
# for the *output* style/language; an English-language line nudges detection
# toward English on borderline audio (and so on for the others).
_LANGUAGE_PRIMERS: dict[str, str] = {
    "en": "This is a voice note.",
    "ar": "هذه ملاحظة صوتية.",
    "fr": "Ceci est une note vocale.",
    "es": "Esto es una nota de voz.",
}


async def transcribe_audio(file: UploadFile, language: str | None = None) -> str:
    """Send audio bytes to OpenAI Whisper and return raw transcription text.

    `language` is an ISO-639-1 hint (``en``/``ar``/``fr``/``es``). When set,
    Whisper transcribes in that language instead of auto-detecting — this is
    the fix for cases where auto-detect locks onto the wrong language on
    short or accented clips. ``None`` preserves the previous auto-detect
    behavior.

    Raises TranscriptionError on any upstream/SDK failure.
    """
    client = _get_client()
    audio_bytes = await file.read()
    if not audio_bytes:
        raise TranscriptionError("Uploaded audio file is empty")

    # Defense in depth: the route already rejects `file.size > limit`, but
    # `file.size` can be None when no Content-Length is sent. Re-check post-read.
    max_bytes = settings.MAX_UPLOAD_MB * 1024 * 1024
    if len(audio_bytes) > max_bytes:
        raise TranscriptionError(
            f"Audio file exceeds the {settings.MAX_UPLOAD_MB} MB limit"
        )

    extra: dict = {}
    if language:
        extra["language"] = language
        primer = _LANGUAGE_PRIMERS.get(language)
        if primer:
            extra["prompt"] = primer

    started = perf_counter()
    try:
        response = await client.audio.transcriptions.create(
            model=settings.WHISPER_MODEL,
            file=(
                file.filename or "audio.m4a",
                audio_bytes,
                file.content_type or "audio/mp4",
            ),
            **extra,
        )
    except APITimeoutError as exc:
        logger.warning("Whisper request timed out after %.1fs", settings.OPENAI_TIMEOUT_SECONDS)
        raise TranscriptionError("Transcription timed out — please try again") from exc
    except OpenAIError as exc:
        logger.exception("OpenAI API error during transcription")
        raise TranscriptionError(f"Whisper API error: {exc}") from exc
    except Exception as exc:  # noqa: BLE001 — last-resort safety net
        logger.exception("Unexpected error during transcription")
        raise TranscriptionError("Unexpected error during transcription") from exc

    elapsed_ms = (perf_counter() - started) * 1000
    text = response.text or ""
    logger.info(
        "transcription ok bytes=%d chars=%d lang=%s elapsed_ms=%.0f",
        len(audio_bytes),
        len(text),
        language or "auto",
        elapsed_ms,
    )
    return text
