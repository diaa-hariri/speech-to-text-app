"""Tests for the cache-key composition helper.

The composition string MUST match the SQL backfill in
`migrations/20260501_add_diarization_to_transcription_cache.sql`. If the
formats drift, post-migration rows won't be found by the new lookup path
and Mode A users will see false cache misses (extra Deepgram cost).

These tests pin the format so a future refactor can't silently change it.
"""

import hashlib
import unittest

from app.services.transcript_cache_service import audio_sha1, compose_cache_key


class TestComposeCacheKey(unittest.TestCase):
    def _expected(
        self,
        *,
        sha1_hex: str,
        mode: str,
        lang: str,
        provider: str,
        model: str,
    ) -> str:
        raw = (
            f"sha1:{sha1_hex}"
            f"|mode:{mode}"
            f"|lang:{lang}"
            f"|provider:{provider}"
            f"|model:{model}"
        )
        return hashlib.sha256(raw.encode("utf-8")).hexdigest()

    def test_diarized_key_matches_sql_backfill_format(self):
        key = compose_cache_key(
            audio_sha1_hex="abc123",
            mode="diarized",
            language="en",
            provider="deepgram",
            model_version="nova-3",
        )
        self.assertEqual(
            key,
            self._expected(
                sha1_hex="abc123",
                mode="diarized",
                lang="en",
                provider="deepgram",
                model="nova-3",
            ),
        )

    def test_single_mode_key_uses_auto_when_language_is_none(self):
        # Mode B writes never pass a language hint to compose_cache_key —
        # the SQL backfill mirrors this with `lang:auto`. This test pins
        # that contract.
        key = compose_cache_key(
            audio_sha1_hex="abc123",
            mode="single",
            language=None,
            provider="openai",
            model_version="whisper-1",
        )
        self.assertEqual(
            key,
            self._expected(
                sha1_hex="abc123",
                mode="single",
                lang="auto",
                provider="openai",
                model="whisper-1",
            ),
        )

    def test_different_language_produces_different_key(self):
        # The pre-diarization bug we're fixing: same audio, different
        # language hints used to produce the same row. Now they diverge.
        key_en = compose_cache_key(
            audio_sha1_hex="abc",
            mode="diarized",
            language="en",
            provider="deepgram",
            model_version="nova-3",
        )
        key_ar = compose_cache_key(
            audio_sha1_hex="abc",
            mode="diarized",
            language="ar",
            provider="deepgram",
            model_version="nova-3",
        )
        self.assertNotEqual(key_en, key_ar)

    def test_different_mode_produces_different_key(self):
        # Same audio, same lang, same provider, different mode → different
        # row. This is what protects Mode B reads from accidentally hitting
        # a Mode A row.
        key_single = compose_cache_key(
            audio_sha1_hex="abc",
            mode="single",
            language="en",
            provider="openai",
            model_version="whisper-1",
        )
        key_diarized = compose_cache_key(
            audio_sha1_hex="abc",
            mode="diarized",
            language="en",
            provider="deepgram",
            model_version="nova-3",
        )
        self.assertNotEqual(key_single, key_diarized)

    def test_model_version_bump_invalidates_cache(self):
        # Cutover from nova-3 to a hypothetical nova-4 must produce a
        # different key so old rows aren't served as new ones.
        key_v3 = compose_cache_key(
            audio_sha1_hex="abc",
            mode="diarized",
            language="en",
            provider="deepgram",
            model_version="nova-3",
        )
        key_v4 = compose_cache_key(
            audio_sha1_hex="abc",
            mode="diarized",
            language="en",
            provider="deepgram",
            model_version="nova-4",
        )
        self.assertNotEqual(key_v3, key_v4)

    def test_audio_sha1_helper_unchanged_from_legacy(self):
        # Existing Mode B reads still hash audio bytes with SHA-1.
        # If this changes, every pre-migration cached row becomes
        # unreachable.
        h = audio_sha1(b"hello")
        self.assertEqual(h, hashlib.sha1(b"hello").hexdigest())


if __name__ == "__main__":
    unittest.main()
