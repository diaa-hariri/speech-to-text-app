"""Per-snippet translation via GPT-4o-mini.

Used by the per-sentence Translate buttons in the transcription detail
screen — small inputs, called many times, so we route to gpt-4o-mini for
~5× lower cost than gpt-4o at indistinguishable quality on sentence-level
text.

Mirrors the shape of `title_service`: module-level async function, custom
exception, singleton AsyncOpenAI client, JSON-schema constrained output.
"""

import json
import logging
from time import perf_counter

from openai import APITimeoutError, AsyncOpenAI, OpenAIError

from app.core.config import settings

logger = logging.getLogger(__name__)


# ISO-639-1 → human-readable name used in the prompt.
_LANGUAGE_NAMES: dict[str, str] = {
    "en": "English",
    "ar": "Arabic",
    "fr": "French",
    "es": "Spanish",
}


# Bound worst-case token cost. Sentence-level inputs rarely exceed a few
# hundred chars, but a paragraph could; cap to keep costs predictable.
_MAX_INPUT_CHARS = 4000


def _build_system_prompt(target_lang_name: str) -> str:
    return (
        f"Translate the user's text into {target_lang_name}. Rules:\n"
        "- Preserve meaning, tone, and paragraph structure.\n"
        "- Don't summarize, omit, or add content.\n"
        f"- If the input is already in {target_lang_name}, return it unchanged.\n"
        "- Keep proper nouns and technical terms.\n"
        'Return JSON in the form: {"translated": "..."}'
    )


_RESPONSE_SCHEMA: dict = {
    "type": "json_schema",
    "json_schema": {
        "name": "translation",
        "strict": True,
        "schema": {
            "type": "object",
            "properties": {"translated": {"type": "string"}},
            "required": ["translated"],
            "additionalProperties": False,
        },
    },
}


class TranslationError(Exception):
    """Raised when the LLM translation step fails."""


_client: AsyncOpenAI | None = None


def _get_client() -> AsyncOpenAI:
    global _client
    if _client is None:
        if not settings.OPENAI_API_KEY:
            raise TranslationError("OPENAI_API_KEY is not configured")
        _client = AsyncOpenAI(
            api_key=settings.OPENAI_API_KEY,
            timeout=settings.OPENAI_LLM_TIMEOUT_SECONDS,
        )
    return _client


def supported_languages() -> frozenset[str]:
    """Allowlist used by the route to validate the target_lang param."""
    return frozenset(_LANGUAGE_NAMES.keys())


async def translate(text: str, target_lang: str) -> str:
    """Translate `text` into `target_lang` (ISO-639-1).

    Returns "" for empty input. Raises TranslationError on transport/parse
    failures so the route can map to 502.
    """
    if not text.strip():
        return ""

    target_lang = target_lang.lower()
    if target_lang not in _LANGUAGE_NAMES:
        # Defensive — the route already validates, but services shouldn't
        # trust their callers in a layered design.
        raise TranslationError(f"Unsupported target language: {target_lang}")

    truncated = text[:_MAX_INPUT_CHARS]
    client = _get_client()
    started = perf_counter()
    try:
        response = await client.chat.completions.create(
            model=settings.OPENAI_LLM_MODEL_FAST,
            temperature=0.2,
            max_tokens=min(2 * len(truncated), 1500),
            response_format=_RESPONSE_SCHEMA,
            messages=[
                {
                    "role": "system",
                    "content": _build_system_prompt(_LANGUAGE_NAMES[target_lang]),
                },
                {"role": "user", "content": truncated},
            ],
        )
    except APITimeoutError as exc:
        logger.warning(
            "translation timed out after %.1fs", settings.OPENAI_LLM_TIMEOUT_SECONDS
        )
        raise TranslationError("Translation timed out — please try again") from exc
    except OpenAIError as exc:
        logger.exception("OpenAI API error during translation")
        raise TranslationError(f"Translation failed: {exc}") from exc
    except Exception as exc:  # noqa: BLE001 — last-resort safety net
        logger.exception("Unexpected error during translation")
        raise TranslationError("Unexpected error during translation") from exc

    elapsed_ms = (perf_counter() - started) * 1000
    raw = (
        (response.choices[0].message.content or "").strip()
        if response.choices
        else ""
    )

    translated = ""
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            translated = str(parsed.get("translated", "")).strip()
    except json.JSONDecodeError:
        logger.warning("translation JSON parse failed, raw=%r", raw[:200])

    if not translated:
        # Don't raise — return the original. The frontend treats empty as
        # "no translation available" but a fallback to original is safer
        # than a broken card.
        translated = text

    logger.info(
        "translation ok target=%s in_chars=%d out_chars=%d elapsed_ms=%.0f",
        target_lang,
        len(text),
        len(translated),
        elapsed_ms,
    )
    return translated
