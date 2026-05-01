"""Standalone Deepgram connectivity / config check.

Run from `backend/`:
    ./.venv/Scripts/python.exe -m scripts.check_deepgram

Posts ~1 second of silent 16 kHz mono PCM WAV to Deepgram's `listen`
endpoint with diarize=true so the response shape matches what the
production code expects.

Exits 0 on success, 1 on auth/config error, 2 on transient/server error.
Useful before running the full Flutter smoke test — it isolates "is the
API key set right?" from "did Mode A integrate correctly?".

This script does NOT touch Supabase or the FastAPI app. It only needs
DEEPGRAM_API_KEY in `.env` (loaded by the same Settings pickup).
"""

from __future__ import annotations

import asyncio
import struct
import sys

from app.core.config import settings
from app.services.deepgram_service import (
    DiarizationError,
    transcribe_diarized,
)


def _silent_wav(seconds: float = 1.0, sample_rate: int = 16000) -> bytes:
    """Build a minimal 16 kHz mono PCM WAV file containing silence.

    Deepgram accepts this happily and returns an empty word list — that's
    fine. We're verifying the call round-trips, not the transcript quality.
    """
    n_samples = int(seconds * sample_rate)
    pcm_bytes = n_samples * 2  # 16-bit mono = 2 bytes per sample
    chunk_size = 36 + pcm_bytes  # WAV header math

    header = b"RIFF"
    header += struct.pack("<I", chunk_size)
    header += b"WAVE"
    header += b"fmt "
    header += struct.pack("<I", 16)  # subchunk size for PCM
    header += struct.pack("<H", 1)  # audio format = PCM
    header += struct.pack("<H", 1)  # channels = mono
    header += struct.pack("<I", sample_rate)
    header += struct.pack("<I", sample_rate * 2)  # byte rate
    header += struct.pack("<H", 2)  # block align
    header += struct.pack("<H", 16)  # bits per sample
    header += b"data"
    header += struct.pack("<I", pcm_bytes)
    return header + (b"\x00" * pcm_bytes)


async def main() -> int:
    if not settings.DEEPGRAM_API_KEY:
        print(
            "FAIL: DEEPGRAM_API_KEY is not set in your environment / .env.",
            file=sys.stderr,
        )
        return 1

    print(f"Using model: {settings.DEEPGRAM_MODEL}")
    print(f"Timeout:     {settings.DEEPGRAM_TIMEOUT_SECONDS}s")
    print("Posting 1 s of silent WAV to Deepgram /v1/listen ...")

    audio = _silent_wav(seconds=1.0)
    try:
        result = await transcribe_diarized(
            audio,
            content_type="audio/wav",
            language=None,  # auto-detect
        )
    except DiarizationError as exc:
        # 1 s of silence reliably produces "no words" → DiarizationError.
        # That's still a successful round-trip if the cause was the empty
        # transcript, not auth/network. We classify by the exception's
        # `is_config_error` flag.
        if exc.is_config_error:
            print(f"FAIL (config error): {exc}", file=sys.stderr)
            print(
                "Check that DEEPGRAM_API_KEY is the correct project key "
                "and that DEEPGRAM_MODEL is a model your account has "
                "access to.",
                file=sys.stderr,
            )
            return 1
        if "no words" in str(exc).lower():
            # Expected on silent input — the API call itself succeeded.
            print("OK: Deepgram round-trip succeeded (no words for silent input — expected).")
            return 0
        print(f"FAIL (transient): {exc}", file=sys.stderr)
        print(
            "This may be a temporary Deepgram outage or a network issue. "
            "Retry in a minute; if it persists, check status.deepgram.com.",
            file=sys.stderr,
        )
        return 2

    # Unexpected: silence produced words. Still a healthy round-trip.
    print(
        f"OK: Deepgram round-trip succeeded (unexpectedly returned "
        f"{len(result.words)} words for silent input)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
