from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    OPENAI_API_KEY: str = ""

    # Whisper (STT)
    WHISPER_MODEL: str = "whisper-1"
    OPENAI_TIMEOUT_SECONDS: float = 60.0

    # LLM refinement
    OPENAI_LLM_MODEL: str = "gpt-4o"
    # Used for cheap, short tasks (translation, future short summaries).
    OPENAI_LLM_MODEL_FAST: str = "gpt-4o-mini"
    OPENAI_LLM_TIMEOUT_SECONDS: float = 30.0

    # Deepgram (diarization mode A — replaces Whisper for diarized requests
    # only; Mode B / single-speaker still uses Whisper above). Empty key
    # disables Mode A entirely; the orchestrator surfaces a 502 if Mode A
    # is requested without a configured key.
    DEEPGRAM_API_KEY: str = ""
    DEEPGRAM_MODEL: str = "nova-3"
    DEEPGRAM_TIMEOUT_SECONDS: float = 15.0

    # Supabase auth — used by /compose to verify the caller's JWT.
    # Found in Supabase dashboard → Project Settings → API → JWT Secret.
    SUPABASE_JWT_SECRET: str = ""

    # Supabase REST — used by session_service to read/write public.sessions
    # and public.transcriptions on behalf of the user (via JWT pass-through,
    # so RLS still enforces ownership).
    SUPABASE_URL: str = ""
    SUPABASE_ANON_KEY: str = ""

    CORS_ORIGINS: list[str] = ["*"]
    MAX_UPLOAD_MB: int = 25

    LOG_LEVEL: str = "INFO"


settings = Settings()
