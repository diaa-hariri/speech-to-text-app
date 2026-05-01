-- Phase 3: transcriptions table + row-level security.
-- Apply via Supabase SQL editor, or `supabase db push` if you use the CLI.

create extension if not exists "pgcrypto";

create table if not exists public.transcriptions (
  id          uuid        primary key default gen_random_uuid(),
  user_id     uuid        not null references auth.users (id) on delete cascade,
  text        text        not null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index if not exists transcriptions_user_id_updated_at_idx
  on public.transcriptions (user_id, updated_at desc);

-- Keep updated_at fresh on UPDATE.
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists transcriptions_set_updated_at on public.transcriptions;
create trigger transcriptions_set_updated_at
  before update on public.transcriptions
  for each row execute function public.set_updated_at();

-- RLS: a user only ever sees / writes their own rows.
alter table public.transcriptions enable row level security;

drop policy if exists "select own transcriptions" on public.transcriptions;
create policy "select own transcriptions"
  on public.transcriptions for select
  using (auth.uid() = user_id);

drop policy if exists "insert own transcriptions" on public.transcriptions;
create policy "insert own transcriptions"
  on public.transcriptions for insert
  with check (auth.uid() = user_id);

drop policy if exists "update own transcriptions" on public.transcriptions;
create policy "update own transcriptions"
  on public.transcriptions for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "delete own transcriptions" on public.transcriptions;
create policy "delete own transcriptions"
  on public.transcriptions for delete
  using (auth.uid() = user_id);
