import logging

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.api.routes import compose, sessions, transcribe, translate
from app.core.config import settings
from app.core.logging_setup import setup_logging

setup_logging()
logger = logging.getLogger(__name__)

if not settings.OPENAI_API_KEY:
    logger.warning("OPENAI_API_KEY is not set — /transcribe will return 502 until configured.")

if not settings.DEEPGRAM_API_KEY:
    logger.warning(
        "DEEPGRAM_API_KEY is not set — /transcribe with mode=diarized will return 502. "
        "Single-mode (Voice note) requests are unaffected."
    )

app = FastAPI(title="Speech-to-Text API", version="0.3.0")

# Per CORS spec, `allow_credentials=True` is incompatible with `allow_origins=["*"]`
# (browsers reject the response). We don't use cookie-based auth — Supabase auth
# happens client-side — so credentials aren't required.
_allow_credentials = "*" not in settings.CORS_ORIGINS
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS,
    allow_credentials=_allow_credentials,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(transcribe.router)
app.include_router(compose.router)
app.include_router(sessions.router)
app.include_router(translate.router)


@app.get("/health")
async def health() -> dict[str, str]:
    return {"status": "ok"}


@app.exception_handler(Exception)
async def unhandled_exception_handler(request: Request, exc: Exception) -> JSONResponse:
    """Last-resort handler so unexpected errors return JSON, not HTML, with a clean message."""
    logger.exception("unhandled error on %s %s", request.method, request.url.path)
    return JSONResponse(
        status_code=500,
        content={"detail": "Internal server error"},
    )
