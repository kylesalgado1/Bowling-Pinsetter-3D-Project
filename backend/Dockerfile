# The backend of BowlingSim2027. docker-compose.yml in the folder above builds and starts it.
#
# The image holds code only. The manuals in data/, the passwords and the key for Claude or Gemini come in when the
# container starts, so an image never contains anything that must not be passed on.
FROM python:3.15-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /srv

COPY requirements.txt backend/requirements.txt
RUN pip install --no-cache-dir --root-user-action=ignore -r backend/requirements.txt

COPY . backend
RUN useradd --system --no-create-home bowlingsim
USER bowlingsim

EXPOSE 8765
HEALTHCHECK --interval=10s --timeout=3s --start-period=90s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8765/health', timeout=2)"]

# Tables first, then the manuals. Both do only what is still missing. If either fails, the service
# starts all the same and /health says what it has to do without.
CMD ["sh", "-c", "python -m backend.db.migrate; python -m backend.documents.ingest; exec python -m uvicorn backend.api.app:app --host 0.0.0.0 --port 8765"]
