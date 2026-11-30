# The receiver (spec 009, DEC-44): Flask under gunicorn, one worker and one thread, since Cloud
# Run sends it one request at a time. Exact pins, so a rebuild from a commit is the same image.
FROM python:3.14.10-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY app.py .

RUN useradd --no-create-home --shell /usr/sbin/nologin receiver
USER receiver

# --timeout 0: Cloud Run's request timeout governs. The factory reads its config per request.
# --no-control-socket: gunicorn 27's control socket wants a home directory, which this user has not.
CMD exec gunicorn --bind ":${PORT:-8080}" --workers 1 --threads 1 --timeout 0 --no-control-socket "app:create_app()"
