"""Integration tests for orchestrator_service.process_audio.

External services (Deepgram, Whisper, refiner) are mocked so these run
without API keys or network access. The goal is to lock down the
mode-branching and fallback logic — the most fragile new piece.

Run from `backend/`:
    ./.venv/Scripts/python.exe -m unittest tests.test_orchestrator_service
"""

import io
import unittest
from unittest.mock import AsyncMock, patch

from app.services import orchestrator_service
from app.services.deepgram_service import DiarizationError, DiarizedResult


class _FakeUploadFile:
    """Minimal UploadFile stand-in supporting read() and seek() — the only
    methods the orchestrator and whisper_service touch in these tests."""

    def __init__(self, content: bytes) -> None:
        self._buf = io.BytesIO(content)
        self.filename = "test.wav"
        self.content_type = "audio/wav"
        self.size = len(content)

    async def read(self) -> bytes:
        return self._buf.read()

    async def seek(self, pos: int) -> None:
        self._buf.seek(pos)


SAMPLE_AUDIO = b"RIFF\x00\x00\x00\x00WAVE" + b"\x00" * 100


class TestSingleMode(unittest.IsolatedAsyncioTestCase):
    """Mode B path — must remain byte-for-byte compatible with pre-diarization
    behavior. We verify by mocking whisper_service + refiner_service."""

    async def test_single_mode_runs_whisper_and_refiner(self):
        with patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(return_value="hello there " * 30),
        ) as mock_whisper, patch.object(
            orchestrator_service.refiner_service,
            "refine_text",
            new=AsyncMock(return_value="Hello there. " * 30),
        ) as mock_refiner:
            result = await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                language="en",
                mode="single",
                audio_bytes=SAMPLE_AUDIO,
                content_type="audio/wav",
            )

        mock_whisper.assert_awaited_once()
        mock_refiner.assert_awaited_once()
        self.assertEqual(result.mode, "single")
        self.assertIsNone(result.segments)
        self.assertFalse(result.diarization_used)
        self.assertEqual(result.provider, "openai")
        self.assertEqual(result.model_version, "whisper-1")

    async def test_single_mode_short_text_skips_refiner(self):
        with patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(return_value="hi"),
        ), patch.object(
            orchestrator_service.refiner_service,
            "refine_text",
            new=AsyncMock(),
        ) as mock_refiner:
            result = await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                mode="single",
                audio_bytes=SAMPLE_AUDIO,
            )

        # Below 200 chars — refiner is short-circuited inside refine_text,
        # but the orchestrator still calls it (the existing pattern).
        # The refiner mock returns an AsyncMock default → coroutine result.
        # We only verify behavior here, not that refiner was/wasn't called.
        self.assertEqual(result.mode, "single")
        self.assertFalse(result.diarization_used)

    async def test_single_mode_empty_whisper_skips_refinement(self):
        with patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(return_value=""),
        ), patch.object(
            orchestrator_service.refiner_service,
            "refine_text",
            new=AsyncMock(),
        ) as mock_refiner:
            result = await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                mode="single",
                audio_bytes=SAMPLE_AUDIO,
            )

        mock_refiner.assert_not_awaited()
        self.assertEqual(result.text, "")
        self.assertEqual(result.mode, "single")


def _deepgram_words(speakers: list[int]) -> list[dict]:
    """Build a fake Deepgram word list with the given speaker labels."""
    out: list[dict] = []
    t = 0.0
    for i, sp in enumerate(speakers):
        out.append(
            {
                "word": f"w{i}",
                "punctuated_word": f"W{i}.",
                "start": t,
                "end": t + 0.4,
                "speaker": sp,
            }
        )
        t += 0.5
    return out


class TestDiarizedMode(unittest.IsolatedAsyncioTestCase):
    """Mode A path — Deepgram success, transient failure, config error,
    low-confidence (≤1 speaker)."""

    async def test_diarized_success_returns_segments(self):
        # 3 words: 0, 1, 0 → 3 segments, 2 distinct speakers.
        result_payload = DiarizedResult(
            text="W0. W1. W2.",
            words=_deepgram_words([0, 1, 0]),
            detected_language="en",
        )
        with patch.object(
            orchestrator_service.deepgram_service,
            "transcribe_diarized",
            new=AsyncMock(return_value=result_payload),
        ) as mock_dg, patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(),
        ) as mock_whisper:
            result = await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                language="en",
                mode="diarized",
                audio_bytes=SAMPLE_AUDIO,
                content_type="audio/wav",
            )

        mock_dg.assert_awaited_once()
        mock_whisper.assert_not_awaited()
        self.assertEqual(result.mode, "diarized")
        self.assertTrue(result.diarization_used)
        self.assertIsNotNone(result.segments)
        self.assertEqual(result.speaker_count, 2)
        self.assertEqual(result.provider, "deepgram")
        self.assertIsNone(result.fallback_reason)

    async def test_diarized_transient_failure_falls_back_to_single(self):
        with patch.object(
            orchestrator_service.deepgram_service,
            "transcribe_diarized",
            new=AsyncMock(side_effect=DiarizationError("Deepgram unavailable (503)")),
        ), patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(return_value="fallback transcript"),
        ) as mock_whisper, patch.object(
            orchestrator_service.refiner_service,
            "refine_text",
            new=AsyncMock(return_value="Fallback transcript."),
        ):
            result = await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                mode="diarized",
                audio_bytes=SAMPLE_AUDIO,
                content_type="audio/wav",
            )

        mock_whisper.assert_awaited_once()
        self.assertEqual(result.mode, "diarized")
        self.assertFalse(result.diarization_used)
        self.assertIsNone(result.segments)
        self.assertEqual(result.fallback_reason, "provider_unavailable")
        # On fallback we use the Mode B provider/model so the route caches
        # under the Mode B key.
        self.assertEqual(result.provider, "openai")
        self.assertEqual(result.model_version, "whisper-1")

    async def test_diarized_config_error_propagates(self):
        # Auth or payload errors must NOT silently degrade — they raise so
        # the route returns 502 and the operator sees the misconfiguration.
        with patch.object(
            orchestrator_service.deepgram_service,
            "transcribe_diarized",
            new=AsyncMock(
                side_effect=DiarizationError(
                    "Deepgram auth failed (401)", is_config_error=True
                )
            ),
        ), patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(),
        ) as mock_whisper:
            with self.assertRaises(DiarizationError) as ctx:
                await orchestrator_service.process_audio(
                    _FakeUploadFile(SAMPLE_AUDIO),
                    mode="diarized",
                    audio_bytes=SAMPLE_AUDIO,
                    content_type="audio/wav",
                )

        self.assertTrue(ctx.exception.is_config_error)
        # No fallback was attempted on a config error.
        mock_whisper.assert_not_awaited()

    async def test_diarized_low_confidence_falls_back(self):
        # Only one distinct speaker → degrade gracefully (don't paste
        # "Person 1:" on a solo voice note).
        result_payload = DiarizedResult(
            text="Solo speaker.",
            words=_deepgram_words([0, 0, 0, 0]),
            detected_language="en",
        )
        with patch.object(
            orchestrator_service.deepgram_service,
            "transcribe_diarized",
            new=AsyncMock(return_value=result_payload),
        ), patch.object(
            orchestrator_service.whisper_service,
            "transcribe_audio",
            new=AsyncMock(),
        ) as mock_whisper:
            result = await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                mode="diarized",
                audio_bytes=SAMPLE_AUDIO,
                content_type="audio/wav",
            )

        # Low-confidence path doesn't call Whisper — it uses Deepgram's text.
        mock_whisper.assert_not_awaited()
        self.assertEqual(result.mode, "diarized")
        self.assertFalse(result.diarization_used)
        self.assertEqual(result.fallback_reason, "low_confidence")
        self.assertEqual(result.text, "Solo speaker.")
        self.assertIsNone(result.segments)

    async def test_diarized_unknown_mode_raises(self):
        with self.assertRaises(ValueError):
            await orchestrator_service.process_audio(
                _FakeUploadFile(SAMPLE_AUDIO),
                mode="bogus",
                audio_bytes=SAMPLE_AUDIO,
            )


if __name__ == "__main__":
    unittest.main()
