"""HTTP surface for session management.

Endpoints:
  POST   /sessions               -> create a new open session (or 409 if one exists)
  GET    /sessions               -> list user's sessions, newest first
  GET    /sessions/{id}          -> session + its transcriptions
  POST   /sessions/{id}/close    -> close (idempotent), generate title

All endpoints require a valid Supabase JWT via `verify_user`.
"""

import logging
from typing import Any

from fastapi import APIRouter, Depends, Header, HTTPException, status
from pydantic import BaseModel, Field

from app.core.auth import verify_user
from app.core.supabase_rest import SupabaseError
from app.services import session_service
from app.services.session_service import (
    OpenSessionExistsError,
    SessionNotFoundError,
)

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/sessions", tags=["sessions"])


class CreateSessionRequest(BaseModel):
    category: str | None = Field(default=None, max_length=64)


class SessionResponse(BaseModel):
    id: str
    user_id: str
    title: str | None = None
    category: str | None = None
    created_at: str
    updated_at: str
    closed_at: str | None = None


class ListSessionsResponse(BaseModel):
    sessions: list[SessionResponse]


class TranscriptionItemResponse(BaseModel):
    id: str
    user_id: str
    session_id: str | None = None
    text: str
    title: str | None = None
    created_at: str
    updated_at: str


class GetSessionResponse(BaseModel):
    session: SessionResponse
    transcriptions: list[TranscriptionItemResponse]


def _bearer(authorization: str) -> str:
    """Strip the `Bearer ` prefix the same way verify_user does."""
    return authorization[len("Bearer ") :]


def _handle_supabase_error(exc: SupabaseError) -> None:
    """Map an unexpected PostgREST failure to a 502."""
    logger.error("supabase error: %s", exc)
    raise HTTPException(
        status_code=status.HTTP_502_BAD_GATEWAY,
        detail=f"Database error: {exc}",
    ) from exc


@router.post("", response_model=SessionResponse, status_code=status.HTTP_201_CREATED)
async def create_session(
    req: CreateSessionRequest,
    user_id: str = Depends(verify_user),
    authorization: str = Header(..., alias="Authorization"),
) -> Any:
    jwt = _bearer(authorization)
    try:
        session = await session_service.create_session(
            jwt=jwt, user_id=user_id, category=req.category
        )
    except OpenSessionExistsError as exc:
        # 409 with the existing session in the body so clients can adopt it
        # rather than refetch.
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail={
                "error": "open_session_exists",
                "session": exc.existing,
            },
        ) from exc
    except SupabaseError as exc:
        _handle_supabase_error(exc)
    return session


@router.get("", response_model=ListSessionsResponse)
async def list_sessions(
    user_id: str = Depends(verify_user),
    authorization: str = Header(..., alias="Authorization"),
) -> Any:
    jwt = _bearer(authorization)
    try:
        sessions = await session_service.list_sessions(jwt=jwt)
    except SupabaseError as exc:
        _handle_supabase_error(exc)
    return {"sessions": sessions}


@router.get("/{session_id}", response_model=GetSessionResponse)
async def get_session(
    session_id: str,
    user_id: str = Depends(verify_user),
    authorization: str = Header(..., alias="Authorization"),
) -> Any:
    jwt = _bearer(authorization)
    try:
        session, transcriptions = await session_service.get_session(
            session_id, jwt=jwt
        )
    except SessionNotFoundError as exc:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Session not found"
        ) from exc
    except SupabaseError as exc:
        _handle_supabase_error(exc)
    return {"session": session, "transcriptions": transcriptions}


@router.post("/{session_id}/close", response_model=SessionResponse)
async def close_session(
    session_id: str,
    user_id: str = Depends(verify_user),
    authorization: str = Header(..., alias="Authorization"),
) -> Any:
    jwt = _bearer(authorization)
    try:
        session = await session_service.close_session(
            session_id, jwt=jwt, user_id=user_id
        )
    except SessionNotFoundError as exc:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Session not found"
        ) from exc
    except SupabaseError as exc:
        _handle_supabase_error(exc)
    return session
