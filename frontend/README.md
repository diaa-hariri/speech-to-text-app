# Speech-to-Text Frontend (Flutter)

Phase 3 Flutter app. Records audio, sends it to the FastAPI backend for Whisper STT + GPT-4o refinement, displays the transcription, saves it locally with Hive, and syncs across devices via Supabase.

## Bootstrap

The `lib/`, `pubspec.yaml`, and `analysis_options.yaml` files are checked in. To generate the native platform folders (`android/`, `ios/`), run from this directory:

```powershell
flutter create . --org com.example --platforms=android,ios --project-name speech_to_text_app
flutter pub get
```

`flutter create .` adds platform folders without overwriting existing source files.

## Required platform edits (after `flutter create`)

### Android — `android/app/src/main/AndroidManifest.xml`

Add inside the `<manifest>` element:

```xml
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.INTERNET" />
```

To allow plain HTTP to the local backend during development, add `android:usesCleartextTraffic="true"` on the `<application>` tag (dev only — remove for production).

In `android/app/build.gradle` set `minSdkVersion 23` (required by the `record` package).

### iOS — `ios/Runner/Info.plist`

```xml
<key>NSMicrophoneUsageDescription</key>
<string>This app records audio for transcription.</string>
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsLocalNetworking</key>
  <true/>
</dict>
```

## Configure Supabase

See `../supabase/README.md` for project setup. Then provide credentials via `--dart-define` at run time.

## Run

Start the backend first (see `../backend/README.md`).

```powershell
# Android emulator (host loopback is 10.0.2.2)
flutter run `
  --dart-define=BACKEND_BASE_URL=http://10.0.2.2:8000 `
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=eyJ...your-anon-key

# iOS simulator / desktop
flutter run `
  --dart-define=BACKEND_BASE_URL=http://localhost:8000 `
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co `
  --dart-define=SUPABASE_ANON_KEY=eyJ...your-anon-key
```

The app refuses to start if `SUPABASE_URL` or `SUPABASE_ANON_KEY` are missing.

## Flow

1. Sign up (or sign in) with email + password.
2. Tap mic → grant permission → speak → tap stop.
3. Status text cycles: **Uploading → Transcribing → Formatting**.
4. Refined text appears, snackbar confirms **Saved & synced**.
5. Tap **History** (top right) — local Hive renders instantly; pull-to-refresh re-syncs from Supabase.
6. Tap account icon → **Sign out**. Local Hive is cleared so the next user starts fresh.

## Sync model

- **Save**: Hive write (always succeeds), then Supabase upsert (best-effort; recovered next sync).
- **Sync** (on app start, on login, on history open / pull-to-refresh): pull rows for the current user from Supabase; for each, write to Hive when remote `updated_at` is newer or local row is missing. Then push any local-only rows for this user.
- **Conflicts**: latest `updated_at` wins.
- No realtime subscriptions in Phase 3.
