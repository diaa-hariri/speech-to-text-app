"""Deepgram diarization client — used for Mode A (multi-speaker) requests.

Mirrors `whisper_service.py` shape: lazy module-level client, typed exception,
timing logs. Returns the raw word list (with `speaker`, `start`, `end`,
`punctuated_word`) plus the smart-formatted transcript. The orchestrator
calls `diarization_merge.merge` on the words to build segments.

15s hard timeout, no retries — fail fast and let the orchestrator fall
back to Whisper+refiner. Retries inside the request would compound user
latency and Deepgram cost on a transient outage.

We intentionally do NOT replace the existing Whisper path. Mode B
continues to call `whisper_service.transcribe_audio` exactly as today.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from time import perf_counter
from typing import Any

import httpx

from app.core.config import settings

logger = logging.getLogger(__name__)


class DiarizationError(Exception):
    """Raised when the Deepgram call fails or returns an unusable payload.

    The orchestrator catches this and falls back to Mode B output, except
    when `is_config_error=True` — auth/payload errors are surfaced as 502
    so configuration bugs fail loud rather than silently degrading every
    diarized request.
    """

    def __init__(self, message: str, *, is_config_error: bool = False) -> None:
        super().__init__(message)
        self.is_config_error = is_config_error


@dataclass(frozen=True)
class DiarizedResult:
    """Payload returned by `transcribe_diarized`."""

    text: str  # Deepgram smart-formatted transcript (already punctuated)
    words: list[dict[str, Any]] = field(default_factory=list)
    detected_language: str | None = None


_DEEPGRAM_URL = "https://api.deepgram.com/v1/listen"

_client: httpx.AsyncClient | None = None


def _get_client() -> httpx.AsyncClient:
    global _client
    if _client is None:
        if not settings.DEEPGRAM_API_KEY:
            raise DiarizationError(
                "DEEPGRAM_API_KEY is not configured", is_config_error=True
            )
        _client = httpx.AsyncClient(timeout=settings.DEEPGRAM_TIMEOUT_SECONDS)
    return _client


async def transcribe_diarized(
    audio_bytes: bytes,
    *,
    content_type: str = "audio/wav",
    language: str | None = None,
) -> DiarizedResult:
    """Send `audio_bytes` to Deepgram with diarization enabled.

    `language` is the same ISO-639-1 hint validated by the route
    (`en`/`ar`/`fr`/`es`); when `None`, Deepgram auto-detects.

    Raises:
        DiarizationError: on timeout, network failure, 5xx, 429, malformed
            response, or 0-word output. `is_config_error=True` flags
            4xx auth/payload bugs that the orchestrator should NOT silently
            fall back from.
    """
    if not audio_bytes:
        raise DiarizationError("audio bytes are empty")

    client = _get_client()

    params: dict[str, str] = {
        "model": settings.DEEPGRAM_MODEL,
        "diarize": "true",
        "punctuate": "true",
        "smart_format": "true",
        # We group ourselves in `diarization_merge.merge`. Utterances would
        # add a parallel grouping that we don't consume.
        "utterances": "false",
    }
    if language:
        params["language"] = language

    headers = {
        "Authorization": f"Token {settings.DEEPGRAM_API_KEY}",
        "Content-Type": content_type or "audio/wav",
    }

    started = perf_counter()
    try:
        response = await client.post(
            _DEEPGRAM_URL,
            params=params,
            headers=headers,
            content=audio_bytes,
        )
    except httpx.TimeoutException as exc:
        logger.warning(
            "Deepgram request timed out after %.1fs",
            settings.DEEPGRAM_TIMEOUT_SECONDS,
        )
        raise DiarizationError("Diarization timed out") from exc
    except httpx.HTTPError as exc:
        logger.exception("Deepgram network error")
        raise DiarizationError(f"Diarization network error: {exc}") from exc

    elapsed_ms = (perf_counter() - started) * 1000

    if response.status_code in (401, 403):
        # Auth — config bug, fail loud.
        logger.error(
            "Deepgram auth failed status=%d body=%s",
            response.status_code,
            response.text[:200],
        )
        raise DiarizationError(
            f"Deepgram auth failed ({response.status_code})",
            is_config_error=True,
        )
    if 400 <= response.status_code < 500 and response.status_code != 429:
        # Other 4xx (payload, model name, parameter): config bug, fail loud.
        logger.error(
            "Deepgram client error status=%d body=%s",
            response.status_code,
            response.text[:200],
        )
        raise DiarizationError(
            f"Deepgram rejected the request ({response.status_code})",
            is_config_error=True,
        )
    if response.status_code >= 500 or response.status_code == 429:
        # Server / rate-limit: degrade to Mode B in the orchestrator.
        logger.warning(
            "Deepgram unavailable status=%d elapsed_ms=%.0f",
            response.status_code,
            elapsed_ms,
        )
        raise DiarizationError(
            f"Deepgram unavailable ({response.status_code})"
        )

    # 2xx — parse defensively. Any shape we don't recognize ⇒ degrade.
    try:
        payload = response.json()
        channel = payload["results"]["channels"][0]
        alt = channel["alternatives"][0]
        text = (alt.get("transcript") or "").strip()
        words = alt.get("words") or []
    except (KeyError, IndexError, ValueError) as exc:
        logger.exception("Deepgram returned unparseable payload")
        raise DiarizationError("Deepgram returned malformed response") from exc

    if not words:
        # No words ⇒ no diarization possible. Treat as low-confidence and
        # let the orchestrator fall back. We still log for observability.
        logger.info("Deepgram returned 0 words elapsed_ms=%.0f", elapsed_ms)
        raise DiarizationError("Deepgram returned no words")

    detected_language = (
        payload.get("results", {}).get("channels", [{}])[0].get("detected_language")
    )

    logger.info(
        "deepgram ok bytes=%d words=%d chars=%d lang=%s detected=%s elapsed_ms=%.0f",
        len(audio_bytes),
        len(words),
        len(text),
        language or "auto",
        detected_language or "?",
        elapsed_ms,
    )

    return DiarizedResult(
        text=text,
        words=words,
        detected_language=detected_language,
    )
