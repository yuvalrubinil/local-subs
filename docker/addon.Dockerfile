FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
WORKDIR /app

COPY pyproject.toml ./
COPY docs/README.md ./docs/
COPY src ./src
RUN pip install . && useradd --system --no-create-home app \
    && mkdir -p /data && chown app /data

USER app
VOLUME /data
EXPOSE 7000
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s CMD ["python", "-m", "addon.healthcheck"]
CMD ["python", "-m", "addon"]
