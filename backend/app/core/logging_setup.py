import logging

from app.core.config import settings

_LOG_FORMAT = "%(asctime)s %(levelname)s %(name)s - %(message)s"


def setup_logging() -> None:
    """Configure root logging once at app startup."""
    logging.basicConfig(level=settings.LOG_LEVEL, format=_LOG_FORMAT, force=True)
