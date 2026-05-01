-- Migration: extend transcription_cache for Mode A (diarized) results.
--
-- This migration is ADDITIVE. After running it:
--   - All EXISTING rows are backfilled with mode='single', provider='openai',
--     model_version='whisper-1', and a recomputed cache_key.
--   - Mode B (single-speaker) reads continue to look up by audio_sha1 + mode='single'
--     and will hit the same rows they hit today.
--   - Mode B writes don't need to change — the new `mode` column defaults to
--     'single', so the existing `put_cached` payload still works.
--   - Mode A (diarized) reads/writes use the new `cache_key` column.
--   - New nullable columns segments / speaker_count store Mode A payload.
--
-- Run this BEFORE deploying the updated FastAPI backend. The new backend
-- still works against pre-migration rows for Mode B reads (the column
-- DEFAULTs cover it), but Mode A inserts will fail without the schema.
--
-- This migration assumes the existing table looks like:
--   public.transcription_cache (
--     id           uuid primary key default gen_random_uuid(),
--     user_id      uuid not null,
--     audio_sha1   text not null,
--     text         text not null,
--     refined      boolean not null default false,
--     created_at   timestamptz not null default now(),
--     UNIQUE (user_id, audio_sha1)            -- ← this is the constraint we relax
--   )
-- Adjust the DROP CONSTRAINT name below if your unique constraint is named
-- differently (check with: \d public.transcription_cache).

BEGIN;

-- 1. Add new nullable columns. All have safe defaults so legacy reads/writes
--    continue to work without backend changes.
ALTER TABLE public.transcription_cache
    ADD COLUMN IF NOT EXISTS mode           text   NOT NULL DEFAULT 'single',
    ADD COLUMN IF NOT EXISTS segments       jsonb,
    ADD COLUMN IF NOT EXISTS speaker_count  int,
    ADD COLUMN IF NOT EXISTS provider       text   NOT NULL DEFAULT 'openai',
    ADD COLUMN IF NOT EXISTS model_version  text   NOT NULL DEFAULT 'whisper-1',
    ADD COLUMN IF NOT EXISTS cache_key      text;

-- 2. Constrain `mode` to the valid set. CHECK constraints are cheap and
--    catch typos in the backend write path.
ALTER TABLE public.transcription_cache
    DROP CONSTRAINT IF EXISTS transcription_cache_mode_check;
ALTER TABLE public.transcription_cache
    ADD CONSTRAINT transcription_cache_mode_check
    CHECK (mode IN ('single', 'diarized'));

-- 3. Backfill cache_key for existing rows. The composition matches the
--    Python helper in transcript_cache_service.compose_cache_key():
--        sha256("sha1:{audio_sha1}|mode:{mode}|lang:auto|provider:{provider}|model:{model_version}")
--    Pre-migration rows didn't track language, so we backfill with 'auto'
--    (the route's existing default). New writes will use the actual hint.
UPDATE public.transcription_cache
SET cache_key = encode(
    digest(
        'sha1:'    || audio_sha1
     || '|mode:'   || mode
     || '|lang:auto'
     || '|provider:' || provider
     || '|model:'  || model_version,
        'sha256'
    ),
    'hex'
)
WHERE cache_key IS NULL;

-- 4. Now that every row has a cache_key, enforce uniqueness on it. This is
--    the canonical lookup key for Mode A (and any future composite-keyed
--    lookups). For Mode B we keep the (user_id, audio_sha1) constraint
--    via a PARTIAL unique index below — this preserves today's "one cached
--    row per user per audio" invariant for Mode B without blocking Mode A
--    rows that share the same audio_sha1.
ALTER TABLE public.transcription_cache
    ALTER COLUMN cache_key SET NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS transcription_cache_cache_key_key
    ON public.transcription_cache (cache_key);

-- 5. Replace the old (user_id, audio_sha1) UNIQUE with a partial index that
--    only applies to Mode B rows. This is what preserves existing Mode B
--    write idempotency (409 on dup is what put_cached relies on at
--    transcript_cache_service.py:54).
--
--    NOTE: adjust the constraint name to match your DB. Common names:
--      transcription_cache_user_id_audio_sha1_key
--      transcription_cache_audio_sha1_key
--    If you don't know the name, run:
--      SELECT conname FROM pg_constraint
--      WHERE conrelid = 'public.transcription_cache'::regclass
--        AND contype = 'u';
ALTER TABLE public.transcription_cache
    DROP CONSTRAINT IF EXISTS transcription_cache_user_id_audio_sha1_key;
ALTER TABLE public.transcription_cache
    DROP CONSTRAINT IF EXISTS transcription_cache_audio_sha1_key;

CREATE UNIQUE INDEX IF NOT EXISTS transcription_cache_mode_b_unique
    ON public.transcription_cache (user_id, audio_sha1)
    WHERE mode = 'single';

-- 6. Helpful read indexes (additive, low cost).
CREATE INDEX IF NOT EXISTS transcription_cache_audio_sha1_idx
    ON public.transcription_cache (audio_sha1);

COMMIT;

-- ROLLBACK NOTE (manual, no automatic down-migration):
-- If you need to revert before any Mode A rows are written:
--   ALTER TABLE public.transcription_cache
--     DROP COLUMN IF EXISTS cache_key,
--     DROP COLUMN IF EXISTS model_version,
--     DROP COLUMN IF EXISTS provider,
--     DROP COLUMN IF EXISTS speaker_count,
--     DROP COLUMN IF EXISTS segments,
--     DROP COLUMN IF EXISTS mode;
--   ALTER TABLE public.transcription_cache
--     ADD CONSTRAINT transcription_cache_user_id_audio_sha1_key UNIQUE (user_id, audio_sha1);
-- Once Mode A rows exist, rollback would lose diarized transcripts — handle
-- with care.
