"""Pure-function merge of Deepgram word-level diarization output into
speaker-labeled segments.

Input shape (subset of Deepgram's `results.channels[0].alternatives[0].words`):
    [
        {"word": "hello", "start": 0.0, "end": 0.5, "speaker": 0,
         "punctuated_word": "Hello,"},
        {"word": "how",   "start": 0.6, "end": 0.8, "speaker": 0,
         "punctuated_word": "how"},
        ...
    ]

Output: a list of `Segment` dicts (already shaped for the `/transcribe`
response payload) by collapsing consecutive same-speaker words.

This module is intentionally I/O-free so the network code in
`deepgram_service.py` can be tested independently from the merge logic.
"""

from __future__ import annotations

from typing import Any, TypedDict


class WhisperWord(TypedDict):
    """Minimal shape we read from Deepgram's word entries.

    `punctuated_word` is preferred over `word` because Deepgram applies
    smart-formatting to the former (capitalization, commas, etc.) which
    matches our existing GPT-4o-mini-refined Mode B output style.
    `speaker` may legally be missing in non-diarized responses; the
    merger treats a missing speaker as 0 to avoid raising on edge cases.
    """

    word: str
    start: float
    end: float
    speaker: int  # may be absent — read defensively via .get


class Segment(TypedDict):
    speaker_id: int
    speaker_label: str
    text: str
    start: float
    end: float


def _label_for(speaker_id: int) -> str:
    """Per-recording speaker label. NOT a persistent identity — speaker 0
    in clip A is not the same human as speaker 0 in clip B.
    """
    return f"Person {speaker_id + 1}"


def merge(words: list[dict[str, Any]]) -> list[Segment]:
    """Group consecutive same-speaker words into segments.

    - Empty input → empty list.
    - Single speaker across the whole clip → exactly one segment.
    - Speaker change → start a new segment.
    - Words missing `speaker` are folded into the previous segment if one
      exists, otherwise into a new speaker-0 segment.
    - `punctuated_word` is preferred over `word`; words are space-joined.
    """
    if not words:
        return []

    segments: list[Segment] = []
    for w in words:
        token = w.get("punctuated_word") or w.get("word") or ""
        if not token:
            continue

        speaker = w.get("speaker")
        if speaker is None:
            speaker = segments[-1]["speaker_id"] if segments else 0

        start = float(w.get("start", 0.0))
        end = float(w.get("end", start))

        if segments and segments[-1]["speaker_id"] == speaker:
            current = segments[-1]
            current["text"] = f"{current['text']} {token}".strip()
            current["end"] = max(current["end"], end)
        else:
            segments.append(
                Segment(
                    speaker_id=int(speaker),
                    speaker_label=_label_for(int(speaker)),
                    text=token,
                    start=start,
                    end=end,
                )
            )

    return segments


def speaker_count(segments: list[Segment]) -> int:
    """Distinct speaker count across the recording."""
    return len({s["speaker_id"] for s in segments})


def join_text(segments: list[Segment]) -> str:
    """Concatenate segment texts with spaces — used to populate the
    backwards-compatible top-level `text` field. Older clients that read
    `decoded["text"]` get a flat transcription, exactly as today.
    """
    return " ".join(s["text"] for s in segments).strip()
