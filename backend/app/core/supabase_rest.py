"""Thin async wrapper over Supabase's PostgREST API.

The backend doesn't hold a service-role key. Instead, every request forwards
the *user's* JWT (the same one we verified in `verify_user`), so PostgreSQL
row-level security still enforces ownership — the backend is just a routing
layer that adds business logic (session lifecycle, AI title) on top of REST.

Why httpx and not supabase-py: we only need three verbs against two tables.
A 30-line wrapper avoids pulling a heavyweight SDK and keeps JWT pass-through
explicit.
"""

from typing import Any

import httpx
from fastapi import HTTPException, status

from app.core.config import settings


_TIMEOUT = 10.0  # Postgres calls should be sub-second; 10s is a generous ceiling.


class SupabaseError(Exception):
    """Wraps an unexpected non-2xx response from PostgREST."""

    def __init__(self, status_code: int, body: str) -> None:
        super().__init__(f"Supabase {status_code}: {body[:200]}")
        self.status_code = status_code
        self.body = body


def _require_config() -> None:
    if not settings.SUPABASE_URL or not settings.SUPABASE_ANON_KEY:
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Supabase REST not configured: set SUPABASE_URL and SUPABASE_ANON_KEY.",
        )


async def supabase_request(
    method: str,
    path: str,
    *,
    jwt: str,
    json: Any | None = None,
    params: dict[str, str] | None = None,
    expect_status: int | tuple[int, ...] = (200, 201, 204),
) -> Any:
    """Make a PostgREST call on behalf of the user identified by `jwt`.

    `path` is appended to `${SUPABASE_URL}/rest/v1`.
    Returns the decoded JSON body, or [] for 204 No Content.
    """
    _require_config()

    headers = {
        "apikey": settings.SUPABASE_ANON_KEY,
        "Authorization": f"Bearer {jwt}",
        "Content-Type": "application/json",
        # Always return the affected row(s) so callers can chain on the result.
        "Prefer": "return=representation",
    }

    url = f"{settings.SUPABASE_URL.rstrip('/')}/rest/v1{path}"

    async with httpx.AsyncClient(timeout=_TIMEOUT) as client:
        response = await client.request(
            method.upper(),
            url,
            headers=headers,
            json=json,
            params=params,
        )

    expected = (
        (expect_status,) if isinstance(expect_status, int) else tuple(expect_status)
    )
    if response.status_code not in expected:
        raise SupabaseError(response.status_code, response.text)

    if response.status_code == 204 or not response.content:
        return []
    return response.json()
