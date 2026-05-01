"""Session lifecycle: create / list / fetch / close.

All Supabase calls go through `supabase_rest.supabase_request` which forwards
the user's JWT to PostgREST — RLS on `public.sessions` and
`public.transcriptions` enforces ownership, so this layer only does business
logic (open-session uniqueness, title generation at close, idempotency).
"""

import logging
from datetime import datetime, timezone

from app.core.supabase_rest import SupabaseError, supabase_request
from app.services import title_service

logger = logging.getLogger(__name__)


_TITLE_INPUT_MAX_CHARS = 4000  # mirrors title_service._MAX_INPUT_CHARS


class OpenSessionExistsError(Exception):
    """Raised when create_session is called while the user has an open session."""

    def __init__(self, existing: dict) -> None:
        super().__init__("User already has an open session")
        self.existing = existing


class SessionNotFoundError(Exception):
    """Raised when a session can't be found (or RLS hides it)."""


# ---- helpers ---------------------------------------------------------------


async def _select_session(session_id: str, *, jwt: str) -> dict | None:
    rows = await supabase_request(
        "GET",
        "/sessions",
        jwt=jwt,
        params={"id": f"eq.{session_id}", "select": "*"},
    )
    return rows[0] if rows else None


async def _open_session_for_user(jwt: str) -> dict | None:
    rows = await supabase_request(
        "GET",
        "/sessions",
        jwt=jwt,
        params={"closed_at": "is.null", "select": "*", "limit": "1"},
    )
    return rows[0] if rows else None


# ---- public API used by routes ---------------------------------------------


async def create_session(*, jwt: str, user_id: str, category: str | None = None) -> dict:
    """Insert a new open session. Raises OpenSessionExistsError if one exists."""
    existing = await _open_session_for_user(jwt)
    if existing is not None:
        raise OpenSessionExistsError(existing)

    payload = {"user_id": user_id, "category": category}
    rows = await supabase_request(
        "POST",
        "/sessions",
        jwt=jwt,
        json=payload,
        expect_status=(200, 201),
    )
    if not rows:
        raise SupabaseError(500, "Insert returned no row")
    logger.info("session created user=%s id=%s", user_id, rows[0]["id"])
    return rows[0]


async def list_sessions(*, jwt: str) -> list[dict]:
    return await supabase_request(
        "GET",
        "/sessions",
        jwt=jwt,
        params={"select": "*", "order": "updated_at.desc"},
    )


async def get_session(session_id: str, *, jwt: str) -> tuple[dict, list[dict]]:
    session = await _select_session(session_id, jwt=jwt)
    if session is None:
        raise SessionNotFoundError(session_id)
    transcriptions = await supabase_request(
        "GET",
        "/transcriptions",
        jwt=jwt,
        params={
            "session_id": f"eq.{session_id}",
            "select": "*",
            "order": "created_at.asc",
        },
    )
    return session, transcriptions


async def close_session(session_id: str, *, jwt: str, user_id: str) -> dict:
    """Close the session. Idempotent — re-closing returns the existing record
    without regenerating the title (caps AI cost at one call per session)."""
    session = await _select_session(session_id, jwt=jwt)
    if session is None:
        raise SessionNotFoundError(session_id)

    if session.get("closed_at") is not None:
        logger.info(
            "session close idempotent-skip user=%s id=%s", user_id, session_id
        )
        return session

    transcriptions = await supabase_request(
        "GET",
        "/transcriptions",
        jwt=jwt,
        params={
            "session_id": f"eq.{session_id}",
            "select": "text,created_at",
            "order": "created_at.asc",
        },
    )

    joined = "\n\n---\n\n".join(
        (t.get("text") or "") for t in transcriptions
    )[:_TITLE_INPUT_MAX_CHARS]

    title = ""
    if joined.strip():
        try:
            title = await title_service.generate_title(joined)
        except title_service.TitleError:
            # Don't block the close on AI failure — fall back to timestamp.
            logger.exception(
                "title generation failed during session close — using fallback"
            )
            title = ""

    if not title:
        created = session.get("created_at") or datetime.now(timezone.utc).isoformat()
        try:
            stamp = datetime.fromisoformat(created.replace("Z", "+00:00"))
        except ValueError:
            stamp = datetime.now(timezone.utc)
        title = f"Session — {stamp.strftime('%Y-%m-%d %H:%M')}"

    closed_at = datetime.now(timezone.utc).isoformat()
    rows = await supabase_request(
        "PATCH",
        "/sessions",
        jwt=jwt,
        params={"id": f"eq.{session_id}"},
        json={"title": title, "closed_at": closed_at},
        expect_status=(200, 204),
    )
    if not rows:
        # PATCH with return=representation should return the row; refetch on
        # the unlikely empty case.
        refreshed = await _select_session(session_id, jwt=jwt)
        if refreshed is None:
            raise SupabaseError(500, "Session disappeared after PATCH")
        return refreshed

    logger.info(
        "session closed user=%s id=%s n_transcriptions=%d title_len=%d",
        user_id,
        session_id,
        len(transcriptions),
        len(title),
    )
    return rows[0]
