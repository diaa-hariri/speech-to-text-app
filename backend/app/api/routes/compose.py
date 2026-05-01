"""POST /compose — text-side GPT operations on an existing transcription.

Accepts a transcription text and a set of flags (`want_title`, `want_refined`)
and runs the requested GPT-4o operations in parallel. Designed so that the
caller pays for one HTTP round-trip even when multiple GPT operations are
needed, and so we can later add `want_summary`, `want_tags`, etc. without
adding endpoints.
"""

import asyncio
import logging

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field

from app.core.auth import verify_user
from app.services.refiner_service import RefinementError, refine_text
from app.services.title_service import TitleError, generate_title

logger = logging.getLogger(__name__)
router = APIRouter(tags=["compose"])


class ComposeRequest(BaseModel):
    text: str = Field(..., min_length=1, max_length=20_000)
    want_title: bool = False
    want_refined: bool = False
    language_hint: str | None = None


class ComposeResponse(BaseModel):
    title: str | None = None
    refined: str | None = None


@router.post("/compose", response_model=ComposeResponse)
async def compose(
    req: ComposeRequest,
    user_id: str = Depends(verify_user),
) -> ComposeResponse:
    if not (req.want_title or req.want_refined):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="At least one of want_title or want_refined must be true.",
        )

    logger.info(
        "compose user=%s want_title=%s want_refined=%s in_chars=%d",
        user_id,
        req.want_title,
        req.want_refined,
        len(req.text),
    )

    title_task = (
        asyncio.create_task(generate_title(req.text)) if req.want_title else None
    )
    refined_task = (
        asyncio.create_task(refine_text(req.text)) if req.want_refined else None
    )

    try:
        title = await title_task if title_task is not None else None
        refined = await refined_task if refined_task is not None else None
    except TitleError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Title generation failed: {exc}",
        ) from exc
    except RefinementError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Refinement failed: {exc}",
        ) from exc

    return ComposeResponse(title=title, refined=refined)
