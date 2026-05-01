import logging
from time import perf_counter

from openai import APITimeoutError, AsyncOpenAI, OpenAIError

from app.core.config import settings

logger = logging.getLogger(__name__)


_SYSTEM_PROMPT = (
    "Clean and format the following speech-to-text transcription.\n"
    "Add punctuation, proper sentence structure, and paragraph breaks.\n"
    "Keep the original meaning exactly.\n"
    "Do not add new information.\n"
    "Output must be in the same language as the input. Never translate."
)


class RefinementError(Exception):
    """Raised when the LLM refinement step fails."""


_client: AsyncOpenAI | None = None


def _get_client() -> AsyncOpenAI:
    global _client
    if _client is None:
        if not settings.OPENAI_API_KEY:
            raise RefinementError("OPENAI_API_KEY is not configured")
        _client = AsyncOpenAI(
            api_key=settings.OPENAI_API_KEY,
            timeout=settings.OPENAI_LLM_TIMEOUT_SECONDS,
        )
    return _client


# Below this length, refinement adds little value (short captures are
# already a single sentence) and isn't worth a GPT call.
_MIN_REFINE_CHARS = 200


async def refine_text(text: str) -> str:
    """Send raw transcription text to GPT for cleanup + punctuation.

    Returns the refined text. Raises RefinementError on failure.
    Empty input AND short captures (`< _MIN_REFINE_CHARS`) are returned
    unchanged with no LLM call — Phase 1 cost optimization.
    """
    stripped = text.strip()
    if not stripped:
        return text
    if len(stripped) < _MIN_REFINE_CHARS:
        logger.info("refinement skip short_chars=%d", len(stripped))
        return text

    client = _get_client()
    started = perf_counter()
    try:
        response = await client.chat.completions.create(
            # Phase 1 cost optimization: route refinement to the fast/cheap
            # model. Punctuation + paragraph breaks don't need gpt-4o.
            model=settings.OPENAI_LLM_MODEL_FAST,
            temperature=0.2,
            messages=[
                {"role": "system", "content": _SYSTEM_PROMPT},
                {"role": "user", "content": text},
            ],
        )
    except APITimeoutError as exc:
        logger.warning("LLM refinement timed out after %.1fs", settings.OPENAI_LLM_TIMEOUT_SECONDS)
        raise RefinementError("Formatting timed out — please try again") from exc
    except OpenAIError as exc:
        logger.exception("OpenAI API error during refinement")
        raise RefinementError(f"Formatting failed: {exc}") from exc
    except Exception as exc:  # noqa: BLE001 — last-resort safety net
        logger.exception("Unexpected error during refinement")
        raise RefinementError("Unexpected error during formatting") from exc

    elapsed_ms = (perf_counter() - started) * 1000
    if not response.choices:
        raise RefinementError("LLM returned no choices")
    refined = (response.choices[0].message.content or "").strip()
    logger.info(
        "refinement ok model=%s in_chars=%d out_chars=%d elapsed_ms=%.0f",
        settings.OPENAI_LLM_MODEL_FAST,
        len(text),
        len(refined),
        elapsed_ms,
    )

    # Defensive: if the model returned nothing, fall back to the raw text
    # rather than wiping the user's recording.
    return refined or text
