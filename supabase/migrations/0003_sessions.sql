-- Session Management: group transcriptions into recording sessions.
-- A session opens on first record (closed_at IS NULL), closes on user action,
-- and at close time the backend generates a title via GPT-4o.

create table if not exists public.sessions (
  id          uuid        primary key default gen_random_uuid(),
  user_id     uuid        not null references auth.users (id) on delete cascade,
  title       text,                              -- null until close (or user-set)
  category    text,                              -- 'meeting', 'idea', etc.; nullable
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  closed_at   timestamptz                         -- null while open
);

create index if not exists sessions_user_id_updated_at_idx
  on public.sessions (user_id, updated_at desc);

-- O(1) lookup of "the user's open session" — used by /sessions create-or-409.
create index if not exists sessions_user_id_open_idx
  on public.sessions (user_id) where closed_at is null;

-- Reuse the trigger function defined in 0001_init.sql.
drop trigger if exists sessions_set_updated_at on public.sessions;
create trigger sessions_set_updated_at
  before update on public.sessions
  for each row execute function public.set_updated_at();

alter table public.sessions enable row level security;

drop policy if exists "select own sessions" on public.sessions;
create policy "select own sessions"
  on public.sessions for select
  using (auth.uid() = user_id);

drop policy if exists "insert own sessions" on public.sessions;
create policy "insert own sessions"
  on public.sessions for insert
  with check (auth.uid() = user_id);

drop policy if exists "update own sessions" on public.sessions;
create policy "update own sessions"
  on public.sessions for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "delete own sessions" on public.sessions;
create policy "delete own sessions"
  on public.sessions for delete
  using (auth.uid() = user_id);

-- Link transcriptions to sessions. Nullable so legacy rows + standalone
-- recordings still work. ON DELETE SET NULL preserves the transcription
-- if its session is removed.
alter table public.transcriptions
  add column if not exists session_id uuid
  references public.sessions(id) on delete set null;

create index if not exists transcriptions_session_id_created_at_idx
  on public.transcriptions (session_id, created_at);
