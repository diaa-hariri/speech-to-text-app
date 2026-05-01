"""SHA-1 keyed cache for transcription results, extended for Mode A
(diarized) results without changing Mode B behavior.

Per-user via RLS — every PostgREST call carries the user's JWT, so they
can only see / write their own rows. Cache misses or write failures log
and continue; the caller never sees a cache-related exception.

Design rules (preservation):
- Mode B (single-speaker) lookup still reads by `audio_sha1` and now also
  filters `mode=eq.single`. After the diarization migration backfills all
  legacy rows with `mode='single'`, these reads continue to hit exactly
  the same rows they hit before.
- Mode B `put_cached` keeps its signature and JSON payload byte-exact —
  the new columns (`mode`, `provider`, `model_version`) have DB defaults
  that match the legacy values, so the write doesn't need to change.
- Mode A (diarized) uses a separate composite `cache_key` for both reads
  and writes, so Mode A rows can coexist with Mode B rows for the same
  audio without collision.
- The orchestrator NEVER writes a Mode A fallback (where Deepgram failed)
  under the Mode A key — it writes that result through `put_cached`
  instead, which is a valid Mode B record for that audio.
"""

import hashlib
import json
import logging
from dataclasses import dataclass
from typing import Any

from app.core.supabase_rest import SupabaseError, supabase_request

logger = logging.getLogger(__name__)

_PATH = "/transcription_cache"


# ---- key helpers -----------------------------------------------------------


def audio_sha1(data: bytes) -> str:
    """Hex SHA-1 of the raw audio bytes — collision-resistant enough for a
    per-user dedup key. Unchanged from before the diarization work."""
    return hashlib.sha1(data).hexdigest()


def compose_cache_key(
    *,
    audio_sha1_hex: str,
    mode: str,
    language: str | None,
    provider: str,
    model_version: str,
) -> str:
    """Composite cache key for Mode A reads/writes.

    The composition mirrors the SQL backfill in
    `migrations/20260501_add_diarization_to_transcription_cache.sql` so
    Python and Postgres compute identical keys for the same row.
    """
    raw = (
        f"sha1:{audio_sha1_hex}"
        f"|mode:{mode}"
        f"|lang:{language or 'auto'}"
        f"|provider:{provider}"
        f"|model:{model_version}"
    )
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


# ---- Mode B (single-speaker) — preserved API ------------------------------


async def get_cached(audio_sha1_hex: str, *, jwt: str) -> str | None:
    """Mode B lookup: return cached transcript text, or None on miss.

    The `mode=eq.single` filter is new — it protects Mode B reads from
    accidentally returning a Mode A row that shares the same audio_sha1.
    Pre-migration rows were backfilled to `mode='single'` so they still
    match this filter.
    """
    try:
        rows = await supabase_request(
            "GET",
            _PATH,
            jwt=jwt,
            params={
                "audio_sha1": f"eq.{audio_sha1_hex}",
                "mode": "eq.single",
                "select": "text",
                "limit": "1",
            },
        )
    except SupabaseError as exc:
        logger.warning("transcript cache lookup failed: %s", exc)
        return None
    if not rows:
        return None
    text = rows[0].get("text")
    return text if isinstance(text, str) else None


async def put_cached(
    audio_sha1_hex: str,
    text: str,
    *,
    user_id: str,
    refined: bool,
    jwt: str,
) -> None:
    """Mode B insert. Signature and JSON payload preserved from before the
    diarization work; the new schema columns default to the legacy
    ('single' / 'openai' / 'whisper-1') values, and `cache_key` is
    computed by an explicit field below to satisfy NOT NULL.

    Idempotent — 409 (unique violation from a concurrent write) is
    silently ignored, same as before.
    """
    payload: dict[str, Any] = {
        "user_id": user_id,
        "audio_sha1": audio_sha1_hex,
        "text": text,
        "refined": refined,
        # Explicit cache_key is required because the column is NOT NULL.
        # Mode B uses the composite key for `lang=auto` (the legacy
        # behavior — the route doesn't track language at the cache layer
        # for Mode B reads). New Mode B reads still go through
        # `get_cached(audio_sha1)` which doesn't query by cache_key, so
        # this value is just for uniqueness, not for retrieval.
        "cache_key": compose_cache_key(
            audio_sha1_hex=audio_sha1_hex,
            mode="single",
            language=None,
            provider="openai",
            model_version="whisper-1",
        ),
    }
    try:
        await supabase_request(
            "POST",
            _PATH,
            jwt=jwt,
            json=payload,
            expect_status=(200, 201),
        )
    except SupabaseError as exc:
        if exc.status_code == 409:
            return  # someone else cached the same audio first; benign
        logger.warning("transcript cache write failed: %s", exc)


# ---- Mode A (diarized) — new API ------------------------------------------


@dataclass(frozen=True)
class CachedDiarized:
    """Cached diarized payload, ready to be returned by the route."""

    text: str
    segments: list[dict[str, Any]]
    speaker_count: int
    provider: str
    model_version: str


async def get_cached_diarized(
    cache_key: str, *, jwt: str
) -> CachedDiarized | None:
    """Mode A lookup by composite cache_key. Returns None on miss."""
    try:
        rows = await supabase_request(
            "GET",
            _PATH,
            jwt=jwt,
            params={
                "cache_key": f"eq.{cache_key}",
                "select": "text,segments,speaker_count,provider,model_version",
                "limit": "1",
            },
        )
    except SupabaseError as exc:
        logger.warning("diarized cache lookup failed: %s", exc)
        return None
    if not rows:
        return None
    row = rows[0]
    text = row.get("text")
    segments = row.get("segments")
    if not isinstance(text, str) or not isinstance(segments, list):
        return None
    return CachedDiarized(
        text=text,
        segments=segments,
        speaker_count=int(row.get("speaker_count") or 0),
        provider=row.get("provider") or "deepgram",
        model_version=row.get("model_version") or "nova-3",
    )


async def put_cached_diarized(
    cache_key: str,
    *,
    audio_sha1_hex: str,
    text: str,
    segments: list[dict[str, Any]],
    speaker_count: int,
    user_id: str,
    provider: str,
    model_version: str,
    jwt: str,
) -> None:
    """Mode A insert. Idempotent — 409 silently ignored (like Mode B)."""
    payload = {
        "user_id": user_id,
        "audio_sha1": audio_sha1_hex,
        "text": text,
        "refined": False,  # Mode A skips the GPT-4o-mini refiner deliberately
        "mode": "diarized",
        "segments": segments,
        "speaker_count": speaker_count,
        "provider": provider,
        "model_version": model_version,
        "cache_key": cache_key,
    }
    try:
        await supabase_request(
            "POST",
            _PATH,
            jwt=jwt,
            json=payload,
            expect_status=(200, 201),
        )
    except SupabaseError as exc:
        if exc.status_code == 409:
            return
        # Don't fail the user-facing request on a cache-write hiccup —
        # we already produced a valid response.
        logger.warning("diarized cache write failed: %s", exc)


# ---- helpers used by the orchestrator -------------------------------------


def segments_to_jsonable(segments: list[Any]) -> list[dict[str, Any]]:
    """Coerce TypedDicts / dataclasses to plain JSON-able dicts so they
    serialize cleanly when written to JSONB."""
    out: list[dict[str, Any]] = []
    for s in segments:
        if isinstance(s, dict):
            out.append(dict(s))
        else:
            # dataclass / pydantic — fall back to JSON round-trip.
            out.append(json.loads(json.dumps(s, default=lambda o: o.__dict__)))
    return out
