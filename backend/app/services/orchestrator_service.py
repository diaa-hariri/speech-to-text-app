"""End-to-end transcription pipeline.

Mode B (single, EXISTING — byte-for-byte unchanged):
    Whisper STT → GPT-4o-mini refiner (≥200 chars) → text

Mode A (diarized, NEW):
    Deepgram (ASR + diarization, smart-formatted) → diarization_merge →
    speaker-labeled segments. The GPT-4o-mini refiner is intentionally
    NOT run in Mode A — Deepgram's `smart_format=true` already
    punctuates, and refining either per-segment (loses cross-utterance
    context) or whole-text-then-remap (drifts against word timestamps)
    both produce strictly worse output than skipping it.

On any non-config Deepgram failure (timeout / 5xx / 429 / malformed /
zero-word / detected-single-speaker) the orchestrator gracefully
degrades to the Mode B path and surfaces `fallback_reason` so the
caller can render an honest "speakers couldn't be detected" banner.
On a config-level Deepgram failure (auth / payload / model name) the
exception bubbles so the route returns 502 — config bugs should fail
loud, not silently degrade every diarized request.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from typing import Any

from fastapi import UploadFile

from app.services import (
    deepgram_service,
    diarization_merge,
    refiner_service,
    whisper_service,
)
from app.services.deepgram_service import DiarizationError

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class ProcessedTranscription:
    """Structured pipeline result. The route serializes this into the
    public JSON response and decides which cache to write to."""

    text: str
    mode: str  # "single" | "diarized"
    segments: list[dict[str, Any]] | None
    speaker_count: int | None
    diarization_used: bool
    fallback_reason: str | None
    provider: str
    model_version: str


def _single_result(text: str) -> ProcessedTranscription:
    return ProcessedTranscription(
        text=text,
        mode="single",
        segments=None,
        speaker_count=None,
        diarization_used=False,
        fallback_reason=None,
        provider="openai",
        model_version="whisper-1",
    )


def _diarized_fallback(text: str, *, reason: str) -> ProcessedTranscription:
    """Mode-B-shaped result returned when a diarized request can't be
    diarized. The route caches this under the Mode B key, NOT the Mode A
    cache_key — that protects the diarized cache from outage poisoning."""
    return ProcessedTranscription(
        text=text,
        mode="diarized",
        segments=None,
        speaker_count=None,
        diarization_used=False,
        fallback_reason=reason,
        provider="openai",
        model_version="whisper-1",
    )


def _diarized_success(
    text: str,
    segments: list[dict[str, Any]],
    speaker_count_value: int,
) -> ProcessedTranscription:
    return ProcessedTranscription(
        text=text,
        mode="diarized",
        segments=segments,
        speaker_count=speaker_count_value,
        diarization_used=True,
        fallback_reason=None,
        provider="deepgram",
        model_version="nova-3",  # tracks settings.DEEPGRAM_MODEL
    )


async def _run_single_pipeline(
    file: UploadFile, *, language: str | None
) -> str:
    """Mode B path. Preserved verbatim from the pre-diarization code."""
    raw_text = await whisper_service.transcribe_audio(file, language=language)
    if not raw_text.strip():
        logger.info("whisper returned empty text — skipping refinement")
        return raw_text
    return await refiner_service.refine_text(raw_text)


async def process_audio(
    file: UploadFile,
    *,
    language: str | None = None,
    mode: str = "single",
    audio_bytes: bytes | None = None,
    content_type: str | None = None,
) -> ProcessedTranscription:
    """End-to-end pipeline.

    `audio_bytes` and `content_type` are populated by the route (which
    already reads bytes for SHA-1). They're only used by the diarized
    path; the single path keeps reading from `file` exactly as before.

    `language` is an optional ISO-639-1 hint forwarded to Whisper /
    Deepgram. Each step raises its own typed exception so the route can
    map them to distinct HTTP errors.
    """
    if mode == "single":
        # EXISTING path — untouched apart from being wrapped in a result struct.
        text = await _run_single_pipeline(file, language=language)
        return _single_result(text)

    if mode != "diarized":
        # Defensive — the route already validates this.
        raise ValueError(f"unsupported mode: {mode!r}")

    # ---- Mode A (diarized) -------------------------------------------------
    if audio_bytes is None:
        # The route should always supply bytes for diarized requests.
        # Fall back to reading them here rather than crashing — diarized
        # users can still get a working result on a misconfigured caller.
        audio_bytes = await file.read()
        await file.seek(0)

    try:
        result = await deepgram_service.transcribe_diarized(
            audio_bytes,
            content_type=content_type or "audio/wav",
            language=language,
        )
    except DiarizationError as exc:
        if exc.is_config_error:
            # Auth / payload / unknown-model → fail loud, route returns 502.
            raise
        # Transient / unavailable → degrade to Mode B output.
        logger.info("diarization failed, falling back to single: %s", exc)
        await file.seek(0)
        fallback_text = await _run_single_pipeline(file, language=language)
        return _diarized_fallback(
            fallback_text, reason="provider_unavailable"
        )

    segments = diarization_merge.merge(result.words)
    distinct_speakers = diarization_merge.speaker_count(segments)

    # Low-confidence guardrail: a "diarized" recording that came back with
    # 0 or 1 speakers is effectively single-speaker. Returning `Person 1:`
    # on a solo voice note is worse UX than just returning the transcript.
    # Use Deepgram's text (already smart-formatted) — no second STT call.
    if distinct_speakers <= 1:
        logger.info(
            "diarization low_confidence speakers=%d — degrading to flat transcript",
            distinct_speakers,
        )
        return _diarized_fallback(result.text, reason="low_confidence")

    # Use the joined segment text rather than Deepgram's top-level
    # transcript — the segments are what the client renders, and joining
    # them keeps `text` and `segments` consistent.
    flat_text = diarization_merge.join_text(segments) or result.text
    return _diarized_success(flat_text, segments, distinct_speakers)
