"""Stdlib unittest — runnable with `python -m unittest backend.tests.test_diarization_merge`
(from the repo root) or `python -m unittest discover -s tests` from `backend/`.
No new dependency added; pytest is not part of the project's requirements.
"""

import unittest

from app.services.diarization_merge import (
    join_text,
    merge,
    speaker_count,
)


def w(word: str, start: float, end: float, speaker: int | None) -> dict:
    """Helper to build a Deepgram-shaped word dict."""
    item = {"word": word, "punctuated_word": word, "start": start, "end": end}
    if speaker is not None:
        item["speaker"] = speaker
    return item


class TestMerge(unittest.TestCase):
    def test_empty_input_returns_empty(self):
        self.assertEqual(merge([]), [])

    def test_single_word_single_speaker(self):
        out = merge([w("Hello.", 0.0, 0.5, 0)])
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["speaker_id"], 0)
        self.assertEqual(out[0]["speaker_label"], "Person 1")
        self.assertEqual(out[0]["text"], "Hello.")
        self.assertAlmostEqual(out[0]["start"], 0.0)
        self.assertAlmostEqual(out[0]["end"], 0.5)

    def test_all_same_speaker_collapses_to_one_segment(self):
        out = merge([
            w("Hello,", 0.0, 0.5, 0),
            w("how", 0.6, 0.8, 0),
            w("are", 0.9, 1.0, 0),
            w("you?", 1.1, 1.5, 0),
        ])
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["text"], "Hello, how are you?")
        self.assertAlmostEqual(out[0]["start"], 0.0)
        self.assertAlmostEqual(out[0]["end"], 1.5)

    def test_two_speakers_alternating(self):
        out = merge([
            w("Hello,", 0.0, 0.5, 0),
            w("how", 0.6, 0.8, 0),
            w("are", 0.9, 1.0, 0),
            w("you?", 1.1, 1.5, 0),
            w("I'm", 1.6, 1.8, 1),
            w("good,", 1.9, 2.2, 1),
            w("thanks.", 2.3, 2.7, 1),
        ])
        self.assertEqual(len(out), 2)
        self.assertEqual(out[0]["speaker_id"], 0)
        self.assertEqual(out[0]["speaker_label"], "Person 1")
        self.assertEqual(out[0]["text"], "Hello, how are you?")
        self.assertEqual(out[1]["speaker_id"], 1)
        self.assertEqual(out[1]["speaker_label"], "Person 2")
        self.assertEqual(out[1]["text"], "I'm good, thanks.")

    def test_speaker_returns_after_break(self):
        # Speaker 0 → 1 → 0 produces three segments (we don't merge non-adjacent runs)
        out = merge([
            w("A", 0.0, 0.1, 0),
            w("B", 0.2, 0.3, 1),
            w("C", 0.4, 0.5, 0),
        ])
        self.assertEqual(len(out), 3)
        self.assertEqual([s["speaker_id"] for s in out], [0, 1, 0])
        self.assertEqual(speaker_count(out), 2)

    def test_missing_speaker_falls_back_to_previous(self):
        # Defensive: a word with no speaker field is folded into the
        # previous segment rather than raising.
        out = merge([
            w("First", 0.0, 0.1, 0),
            w("orphan", 0.2, 0.3, None),
            w("after", 0.4, 0.5, 0),
        ])
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["speaker_id"], 0)
        self.assertEqual(out[0]["text"], "First orphan after")

    def test_missing_speaker_at_start_defaults_to_zero(self):
        out = merge([w("orphan", 0.0, 0.2, None)])
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["speaker_id"], 0)
        self.assertEqual(out[0]["speaker_label"], "Person 1")

    def test_empty_word_string_is_skipped(self):
        out = merge([
            w("Hello.", 0.0, 0.5, 0),
            {"word": "", "punctuated_word": "", "start": 0.6, "end": 0.7, "speaker": 1},
            w("World.", 0.8, 1.0, 1),
        ])
        self.assertEqual(len(out), 2)
        self.assertEqual(out[0]["text"], "Hello.")
        self.assertEqual(out[1]["text"], "World.")

    def test_punctuated_word_preferred_over_word(self):
        out = merge([
            {"word": "hello", "punctuated_word": "Hello,", "start": 0.0, "end": 0.5, "speaker": 0},
        ])
        self.assertEqual(out[0]["text"], "Hello,")

    def test_falls_back_to_word_when_punctuated_missing(self):
        out = merge([
            {"word": "hello", "start": 0.0, "end": 0.5, "speaker": 0},
        ])
        self.assertEqual(out[0]["text"], "hello")

    def test_segment_end_uses_max_word_end(self):
        # Out-of-order ends are handled (Deepgram is monotonic in practice
        # but defensive max guards the invariant).
        out = merge([
            w("A", 0.0, 0.5, 0),
            w("B", 0.4, 1.2, 0),
            w("C", 1.3, 1.4, 0),
        ])
        self.assertEqual(len(out), 1)
        self.assertAlmostEqual(out[0]["end"], 1.4)

    def test_speaker_count_zero_for_empty(self):
        self.assertEqual(speaker_count([]), 0)

    def test_join_text_produces_flat_transcript(self):
        out = merge([
            w("Hello,", 0.0, 0.5, 0),
            w("how", 0.6, 0.8, 0),
            w("are", 0.9, 1.0, 0),
            w("you?", 1.1, 1.5, 0),
            w("I'm", 1.6, 1.8, 1),
            w("good.", 1.9, 2.2, 1),
        ])
        self.assertEqual(join_text(out), "Hello, how are you? I'm good.")

    def test_join_text_empty_for_empty_segments(self):
        self.assertEqual(join_text([]), "")


if __name__ == "__main__":
    unittest.main()
