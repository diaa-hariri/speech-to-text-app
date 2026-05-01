# Supabase setup (Phase 3)

## 1. Create a Supabase project

https://app.supabase.com → **New project** → note the **Project URL** and **anon public** API key.

## 2. Enable email/password auth

**Authentication → Providers → Email** → ensure it's enabled.

For local development you'll usually want to **disable** *Confirm email* (Auth → Providers → Email → uncheck "Confirm email"). Otherwise sign-up returns a session of `null` until the user clicks the confirmation email.

## 3. Apply the schema + RLS

**SQL Editor** → paste `migrations/0001_init.sql` → **Run**.

Or via CLI:

```bash
supabase link --project-ref <ref>
supabase db push
```

The migration creates `public.transcriptions` and enables row-level security so each user only sees their own rows.

## 4. Wire credentials into the Flutter app

Pass them at run-time via `--dart-define`:

```bash
flutter run \
  --dart-define=BACKEND_BASE_URL=http://10.0.2.2:8000 \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=eyJ...your-anon-key
```

The app refuses to start if either Supabase value is missing.
