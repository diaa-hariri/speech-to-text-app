-- Smart Titles: add a nullable `title` column to transcriptions.
-- Existing rows get NULL; the frontend renders a first-line fallback.
-- RLS policies on public.transcriptions inherit automatically (they gate
-- rows on auth.uid() = user_id, not specific columns).

alter table public.transcriptions
  add column if not exists title text;
