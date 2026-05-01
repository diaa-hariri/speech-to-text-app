-- Phase 1 cost optimization: cache transcription results by SHA-1 of the
-- uploaded audio bytes, scoped per-user via RLS. A second upload of the
-- same audio (retry, accidental re-tap) returns instantly with no
-- Whisper API call.

create table if not exists public.transcription_cache (
  id          uuid        primary key default gen_random_uuid(),
  user_id     uuid        not null references auth.users (id) on delete cascade,
  audio_sha1  text        not null,
  text        text        not null,
  refined     boolean     not null default false,
  created_at  timestamptz not null default now()
);

-- One row per (user, audio). Lookups use this index too.
create unique index if not exists transcription_cache_user_hash_idx
  on public.transcription_cache (user_id, audio_sha1);

alter table public.transcription_cache enable row level security;

drop policy if exists "select own cache" on public.transcription_cache;
create policy "select own cache"
  on public.transcription_cache for select
  using (auth.uid() = user_id);

drop policy if exists "insert own cache" on public.transcription_cache;
create policy "insert own cache"
  on public.transcription_cache for insert
  with check (auth.uid() = user_id);

drop policy if exists "delete own cache" on public.transcription_cache;
create policy "delete own cache"
  on public.transcription_cache for delete
  using (auth.uid() = user_id);
