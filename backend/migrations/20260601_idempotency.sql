-- Migration: idempotency for /transcribe (Sprint 1, production hardening).
--
-- Persistent 24h cache of completed /transcribe responses, keyed by either
-- the client-supplied Idempotency-Key header or a derived fingerprint
-- (SHA-256 of audio + mode + language + model). The backend pairs this
-- with a short-lived Redis SET NX PX lock to prevent two workers from
-- running Whisper / Deepgram for the same key concurrently.
--
-- This migration is ADDITIVE. It introduces a new table; nothing existing
-- is altered. Safe to run before or alongside the backend deploy — the
-- backend tolerates the table being absent (idempotency falls back to
-- "every request runs the pipeline", same as today).
--
-- After running:
--   - INSERTs come from the FastAPI backend on behalf of the authenticated
--     user (JWT pass-through, RLS enforces user_id = auth.uid()).
--   - SELECTs hit on retried uploads (same audio + same params) within 24h.
--   - Rows past `expires_at` are reaped by the GC schedule at the bottom.
--
-- Apply via: Supabase Dashboard → SQL Editor → New query → paste → Run.

BEGIN;

CREATE TABLE IF NOT EXISTS public.idempotency_results (
    key             text PRIMARY KEY,
    user_id         uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    response_status int  NOT NULL,
    response_body   jsonb NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    expires_at      timestamptz NOT NULL DEFAULT (now() + interval '24 hours')
);

-- GC scan range — partial would help but full index is fine at this scale.
CREATE INDEX IF NOT EXISTS idempotency_results_expires_idx
    ON public.idempotency_results (expires_at);

-- Per-user cleanup on account deletion (cascade already covers it; the
-- index keeps the FK check fast on user delete).
CREATE INDEX IF NOT EXISTS idempotency_results_user_idx
    ON public.idempotency_results (user_id);

ALTER TABLE public.idempotency_results ENABLE ROW LEVEL SECURITY;

-- One policy per command. Each user only sees / writes their own rows.
DROP POLICY IF EXISTS idempotency_select ON public.idempotency_results;
CREATE POLICY idempotency_select ON public.idempotency_results
    FOR SELECT USING (auth.uid() = user_id);

DROP POLICY IF EXISTS idempotency_insert ON public.idempotency_results;
CREATE POLICY idempotency_insert ON public.idempotency_results
    FOR INSERT WITH CHECK (auth.uid() = user_id);

-- No UPDATE / DELETE policies: the backend never updates rows (idempotent
-- writes go through INSERT … 409-on-conflict), and deletion is left to the
-- GC job below (running as the table owner, bypassing RLS).

COMMIT;

-- ---------------------------------------------------------------------------
-- Hourly GC. Requires the pg_cron extension (default-enabled on Supabase).
-- If the schedule call errors with "extension pg_cron does not exist",
-- enable it via Database → Extensions → pg_cron, or run the DELETE from a
-- backend job instead.
-- ---------------------------------------------------------------------------

-- SELECT cron.schedule(
--     'idempotency-gc',
--     '0 * * * *',
--     $$ DELETE FROM public.idempotency_results WHERE expires_at < now() $$
-- );
