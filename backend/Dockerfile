# syntax=docker/dockerfile:1
FROM python:3.11-slim

# Cleaner container logs and smaller image
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Install dependencies first so this layer is cached as long as
# requirements.txt does not change.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Application code
COPY app ./app

# Drop root: create an unprivileged user and own the app dir
RUN useradd --create-home --shell /usr/sbin/nologin appuser \
    && chown -R appuser:appuser /app
USER appuser

EXPOSE 8000

# Liveness check against the existing GET /health endpoint.
# Uses stdlib urllib so we don't need to install curl.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import urllib.request,sys; \
sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health',timeout=2).status==200 else 1)"

# Production: no --reload. Single worker; scale via orchestrator (compose,
# k8s, ECS) or front with gunicorn if you need multi-worker per container.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
