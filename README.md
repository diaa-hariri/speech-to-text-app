# Speech-to-Text — Phase 3

Multi-device speech-to-text app:

- `backend/` — FastAPI service. Whisper STT + GPT-4o refinement only. **No DB.**
- `frontend/` — Flutter app with Supabase auth + cloud-synced history.
- `supabase/` — SQL migrations + project setup notes.

```
[ Auth (Supabase) ]
        ↓
Flutter app  ──record──►  FastAPI /transcribe
                              ↓
                          orchestrator → Whisper → GPT-4o
                              ↓ {"text": "..."}
                          Flutter UI
                              ├─► Hive (local, instant)
                              └─► Supabase (cloud, multi-device)
```

## Quick start

### 1. Supabase
Follow `supabase/README.md` — create project, enable email/password auth, apply `supabase/migrations/0001_init.sql`.

### 2. Backend
```powershell
cd backend
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
copy .env.example .env
# edit .env, set OPENAI_API_KEY
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

### 3. Frontend
```powershell
cd frontend
flutter create . --org com.example --platforms=android,ios --project-name speech_to_text_app
flutter pub get
# apply the platform manifest edits in frontend/README.md, then:
flutter run `
  --dart-define=BACKEND_BASE_URL=http://10.0.2.2:8000 `
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=eyJ...your-anon-key
```

## Multi-device smoke test

1. Sign up on device A, record a transcription, confirm "Saved & synced".
2. Sign in on device B with the same credentials, open History → pull to refresh → the transcription appears.
3. Record on device B, repeat back to device A.
4. Sign out on device A → local Hive is cleared. Sign in again → history rehydrates from Supabase.

## What's new in Phase 3

- **Supabase auth** — email/password, persisted session, login/register screens, account menu with sign-out.
- **`AuthGate`** — top-level routing widget that swaps login ↔ main app on auth state changes; triggers `sync()` on login and clears local Hive on logout.
- **`TranscriptionRepository`** — single facade over Hive + Supabase. `save()` writes locally then upserts to cloud (best-effort). `sync()` pulls newer remote rows into Hive (last-write-wins via `updated_at`) and pushes any local-only rows.
- **Schema upgrade** — `TranscriptionItem` gains `updatedAt` and `userId`; Hive box renamed to `transcriptions_v2`. UUIDs (uuid v4) replace ms-epoch IDs to match the Supabase `uuid` PK.
- **Row-level security** — Supabase policies ensure each user only ever sees / writes their own rows.
- **History** — pull-to-refresh + manual refresh button trigger `sync()`.

## Constraints honored

- Backend stays AI-only (no DB).
- No realtime subscriptions.
- No state management library (still plain `ChangeNotifier`).
- Sync is intentionally simple: pull-then-push, last-write-wins.
