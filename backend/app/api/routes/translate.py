"""POST /translate — translate a snippet of text into a target language.

Used by the per-sentence Translate buttons. Single small input → single
small output. Caching lives on the client (Hive box) for v1.
"""

import logging

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field

from app.core.auth import verify_user
from app.services import translation_service
from app.services.translation_service import TranslationError

logger = logging.getLogger(__name__)
router = APIRouter(tags=["translate"])


class TranslateRequest(BaseModel):
    text: str = Field(..., min_length=1, max_length=10_000)
    target_lang: str = Field(..., min_length=2, max_length=5)


class TranslateResponse(BaseModel):
    translated: str


@router.post("/translate", response_model=TranslateResponse)
async def translate(
    req: TranslateRequest,
    user_id: str = Depends(verify_user),
) -> TranslateResponse:
    target = req.target_lang.lower()
    if target not in translation_service.supported_languages():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=(
                f"Unsupported target language '{req.target_lang}'. "
                f"Allowed: {sorted(translation_service.supported_languages())}."
            ),
        )

    try:
        translated = await translation_service.translate(req.text, target)
    except TranslationError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=f"Translation failed: {exc}",
        ) from exc

    return TranslateResponse(translated=translated)
