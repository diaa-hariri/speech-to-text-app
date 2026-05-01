"""Side-by-side Whisper vs Deepgram comparison for the pre-flight gate.

Run from `backend/`:
    ./.venv/Scripts/python.exe -m scripts.compare_providers \
        path/to/sample.wav --language en

Prints both providers' transcripts so you can eyeball quality. For the
20-sample pre-flight (5 each en/ar/fr/es), run this script per file and
note which language(s) regress materially.

Decision rule (from the plan):
- WER within ~2 pp → ship pure Deepgram in Mode A across all languages
- One language regresses ≥5 pp or qualitatively garbled → gate that
  language out of Mode A in the route

This script is intentionally read-only — it doesn't touch Supabase or
the cache. Both providers are billed per request, so don't loop it on
hundreds of files unless you mean to.
"""

from __future__ import annotations

import argparse
import asyncio
import io
import sys
from pathlib import Path

from app.services import deepgram_service, diarization_merge
from app.services.deepgram_service import DiarizationError
from app.services.whisper_service import TranscriptionError, transcribe_audio


class _BytesUploadFile:
    """Whisper's transcribe_audio expects an UploadFile-like object."""

    def __init__(self, data: bytes, filename: str = "sample.wav") -> None:
        self._buf = io.BytesIO(data)
        self.filename = filename
        self.content_type = "audio/wav"
        self.size = len(data)

    async def read(self) -> bytes:
        self._buf.seek(0)
        return self._buf.read()

    async def seek(self, pos: int) -> None:
        self._buf.seek(pos)


def _print_section(title: str) -> None:
    print()
    print("=" * 70)
    print(title)
    print("=" * 70)


async def _run_whisper(audio: bytes, language: str | None) -> str | None:
    try:
        return await transcribe_audio(
            _BytesUploadFile(audio),
            language=language,
        )
    except TranscriptionError as exc:
        print(f"  Whisper FAILED: {exc}", file=sys.stderr)
        return None


async def _run_deepgram(
    audio: bytes,
    language: str | None,
) -> tuple[str, list[dict]] | None:
    try:
        result = await deepgram_service.transcribe_diarized(
            audio,
            content_type="audio/wav",
            language=language,
        )
        return result.text, result.words
    except DiarizationError as exc:
        print(f"  Deepgram FAILED: {exc}", file=sys.stderr)
        return None


async def main() -> int:
    parser = argparse.ArgumentParser(
        description="Compare Whisper vs Deepgram on a single WAV file."
    )
    parser.add_argument("audio", type=Path, help="Path to a WAV file")
    parser.add_argument(
        "--language",
        choices=["en", "ar", "fr", "es"],
        default=None,
        help="ISO-639-1 language hint (optional; both providers can auto-detect)",
    )
    args = parser.parse_args()

    if not args.audio.exists():
        print(f"FAIL: file not found: {args.audio}", file=sys.stderr)
        return 1
    audio = args.audio.read_bytes()
    print(f"Comparing providers on {args.audio.name} ({len(audio)} bytes)")
    print(f"Language hint: {args.language or 'auto'}")

    # Run in parallel — they're independent and we want apples-to-apples
    # latency context.
    whisper_task = asyncio.create_task(_run_whisper(audio, args.language))
    deepgram_task = asyncio.create_task(_run_deepgram(audio, args.language))
    whisper_text, deepgram_result = await asyncio.gather(
        whisper_task, deepgram_task
    )

    _print_section("Whisper-1 (current Mode B STT)")
    if whisper_text is None:
        print("(no result)")
    else:
        print(whisper_text.strip() or "(empty transcript)")

    _print_section("Deepgram nova-3 (Mode A STT + diarization)")
    if deepgram_result is None:
        print("(no result)")
    else:
        text, words = deepgram_result
        print(text.strip() or "(empty transcript)")
        segments = diarization_merge.merge(words)
        speakers = diarization_merge.speaker_count(segments)
        print(f"\n--- segments ({len(segments)} turns, {speakers} distinct speakers) ---")
        for s in segments:
            print(
                f"  [{s['start']:6.2f}s → {s['end']:6.2f}s] "
                f"{s['speaker_label']}: {s['text']}"
            )

    _print_section("Quality eyeball checklist")
    print("- Transcripts match in meaning?")
    print("- Word error rate gap <5 pp?")
    print("- Punctuation / casing acceptable in both?")
    print("- Speaker turns assigned correctly (Deepgram only)?")
    print()
    print("If any answer is NO for a given language across multiple samples,")
    print("gate that language out of Mode A per the plan's decision rule.")
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
