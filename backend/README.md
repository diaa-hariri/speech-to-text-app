# Speech-to-Text Backend (FastAPI)

Phase 1 backend that proxies audio uploads to OpenAI Whisper and returns the transcription.

## Setup

```powershell
cd backend
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
copy .env.example .env
# edit .env and set OPENAI_API_KEY
```

## Run

```powershell
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

- API docs: http://localhost:8000/docs
- Health check: http://localhost:8000/health

## Endpoint

`POST /transcribe`

Multipart form-data with a single field `file` (audio file, e.g. `.m4a`).

Returns:
```json
{ "text": "transcribed speech here" }
```

Smoke test:
```powershell
curl.exe -F "file=@sample.m4a;type=audio/mp4" http://localhost:8000/transcribe
```
