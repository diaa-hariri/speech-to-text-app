"""Supabase JWT verification used by authenticated routes (e.g. /compose, /sessions).

Supports both:
  - **HS256** (legacy): signed with the project's JWT secret. Verified locally
    against ``settings.SUPABASE_JWT_SECRET``.
  - **ES256 / RS256** (newer Supabase projects with asymmetric JWT signing keys):
    verified against the project's JWKS endpoint at
    ``<SUPABASE_URL>/auth/v1/.well-known/jwks.json``.

The frontend obtains the access token from
``supabase.auth.currentSession?.accessToken`` and sends it as
``Authorization: Bearer <token>``.
"""

import logging

import jwt
from fastapi import Header, HTTPException, status
from jwt import PyJWKClient, PyJWTError

from app.core.config import settings

logger = logging.getLogger(__name__)

_jwks_client: PyJWKClient | None = None


def _get_jwks_client() -> PyJWKClient | None:
    """Lazily build (and cache) a JWKS client for the configured Supabase project."""
    global _jwks_client
    if _jwks_client is None and settings.SUPABASE_URL:
        url = f"{settings.SUPABASE_URL.rstrip('/')}/auth/v1/.well-known/jwks.json"
        _jwks_client = PyJWKClient(url, cache_keys=True, lifespan=3600)
    return _jwks_client


def _try_hs256(token: str) -> tuple[dict | None, Exception | None]:
    if not settings.SUPABASE_JWT_SECRET:
        return None, None
    try:
        payload = jwt.decode(
            token,
            settings.SUPABASE_JWT_SECRET,
            algorithms=["HS256"],
            audience="authenticated",
        )
        return payload, None
    except PyJWTError as exc:
        return None, exc


def _try_jwks(token: str) -> tuple[dict | None, Exception | None]:
    client = _get_jwks_client()
    if client is None:
        return None, None
    try:
        signing_key = client.get_signing_key_from_jwt(token)
        payload = jwt.decode(
            token,
            signing_key.key,
            algorithms=["ES256", "RS256"],
            audience="authenticated",
        )
        return payload, None
    except PyJWTError as exc:
        return None, exc
    except Exception as exc:  # network / parse failures from PyJWKClient
        logger.warning("JWKS fetch/verify failed: %s", exc)
        return None, exc


async def verify_user(authorization: str = Header(..., alias="Authorization")) -> str:
    """Validate the Supabase JWT and return the user's id (``sub`` claim).

    Tries HS256 first, then ES256/RS256 via JWKS. Raises 401 on any auth
    failure, 500 if the server has neither verifier configured.
    """
    if not authorization.startswith("Bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing bearer token",
        )
    token = authorization[len("Bearer ") :]

    payload, hs_err = _try_hs256(token)
    if payload is None:
        payload, jwks_err = _try_jwks(token)

    if payload is None:
        if not settings.SUPABASE_JWT_SECRET and not settings.SUPABASE_URL:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Auth not configured: set SUPABASE_JWT_SECRET or SUPABASE_URL",
            )
        # Surface the most informative error available.
        last_error = jwks_err or hs_err or "no verifier accepted the token"
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=f"Invalid token: {last_error}",
        )

    sub = payload.get("sub")
    if not sub:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token missing sub claim",
        )
    return sub
