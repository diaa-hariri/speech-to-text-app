"""Smart Titles — generate a short title for a transcription via GPT-4o.

Mirrors the shape of `refiner_service` (module-level async function, custom
exception, singleton AsyncOpenAI client). Differences:
- Uses `response_format` json_schema to constrain the output to {"title": "..."}.
- Truncates input to bound worst-case token cost.
- Falls back to the first line of the input rather than raising on empty/parse
  failure, so the UX always gets *something* back.
"""

import json
import logging
from time import perf_counter

from openai import APITimeoutError, AsyncOpenAI, OpenAIError

from app.core.config import settings

logger = logging.getLogger(__name__)


_SYSTEM_PROMPT = (
    "You generate short titles for voice transcriptions. Rules:\n"
    "- Output 3 to 6 words.\n"
    "- Use the same language as the input text.\n"
    "- No punctuation, no quotes, no trailing period.\n"
    '- Capture the main topic — avoid generic phrases like "Voice note" or "Untitled".\n'
    "- If the input is too short or unclear, return the most informative phrase you can.\n"
    'Return JSON in the form: {"title": "..."}'
)

# Bound worst-case token cost. Char slice is UTF-8 safe in Python.
_MAX_INPUT_CHARS = 4000

_RESPONSE_SCHEMA: dict = {
    "type": "json_schema",
    "json_schema": {
        "name": "title",
        "strict": True,
        "schema": {
            "type": "object",
            "properties": {"title": {"type": "string"}},
            "required": ["title"],
            "additionalProperties": False,
        },
    },
}


class TitleError(Exception):
    """Raised when the LLM title generation step fails."""


_client: AsyncOpenAI | None = None


def _get_client() -> AsyncOpenAI:
    global _client
    if _client is None:
        if not settings.OPENAI_API_KEY:
            raise TitleError("OPENAI_API_KEY is not configured")
        _client = AsyncOpenAI(
            api_key=settings.OPENAI_API_KEY,
            timeout=settings.OPENAI_LLM_TIMEOUT_SECONDS,
        )
    return _client


def _fallback(text: str) -> str:
    first = text.split("\n", 1)[0].strip()
    return first[:60] if first else ""


def _clean(title: str) -> str:
    return title.strip().strip("\"'").rstrip(".!?,")[:80]


async def generate_title(text: str) -> str:
    """Generate a short title for `text`. Returns "" for empty input.

    Never raises on a malformed model response — falls back to the first line
    of the input. Raises TitleError only on transport/auth errors so the route
    can map to a 502.
    """
    if not text.strip():
        return ""

    truncated = text[:_MAX_INPUT_CHARS]
    client = _get_client()
    started = perf_counter()
    try:
        response = await client.chat.completions.create(
            model=settings.OPENAI_LLM_MODEL,
            temperature=0.3,
            max_tokens=60,
            response_format=_RESPONSE_SCHEMA,
            messages=[
                {"role": "system", "content": _SYSTEM_PROMPT},
                {"role": "user", "content": truncated},
            ],
        )
    except APITimeoutError as exc:
        logger.warning(
            "title generation timed out after %.1fs",
            settings.OPENAI_LLM_TIMEOUT_SECONDS,
        )
        raise TitleError("Title generation timed out — please try again") from exc
    except OpenAIError as exc:
        logger.exception("OpenAI API error during title generation")
        raise TitleError(f"Title generation failed: {exc}") from exc
    except Exception as exc:  # noqa: BLE001 — last-resort safety net
        logger.exception("Unexpected error during title generation")
        raise TitleError("Unexpected error during title generation") from exc

    elapsed_ms = (perf_counter() - started) * 1000
    raw = (
        (response.choices[0].message.content or "").strip()
        if response.choices
        else ""
    )

    title = ""
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            title = _clean(str(parsed.get("title", "")))
    except json.JSONDecodeError:
        logger.warning("title JSON parse failed, raw=%r", raw[:200])

    if not title:
        title = _fallback(text)

    logger.info(
        "title ok in_chars=%d out_chars=%d elapsed_ms=%.0f",
        len(text),
        len(title),
        elapsed_ms,
    )
    return title
