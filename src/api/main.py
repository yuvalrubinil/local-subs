import asyncio
import logging
import secrets
from contextlib import asynccontextmanager

import httpx
from fastapi import Depends, FastAPI, HTTPException, Request, Security
from fastapi.security import APIKeyHeader
from pydantic import BaseModel, Field, model_validator

from .cache import LRUCache
from .config import Settings, get_settings
from .llm_client import LLMClient, LLMError, LLMUnavailable
from .prompts import LANGUAGES, build_prompt, resolve_language

log = logging.getLogger("api")


class TranslateRequest(BaseModel):
    texts: list[str] | None = Field(default=None, description="Segments to translate, in order.")
    text: str | None = Field(default=None, description="A single segment (alternative to texts).")
    target_lang: str = Field(description="Target language code, e.g. 'he'.")
    source_lang: str | None = Field(default=None, description="Optional source language code.")

    @model_validator(mode="after")
    def _one_of_text_or_texts(self):
        if (self.text is None) == (self.texts is None):
            raise ValueError("give exactly one of 'text' or 'texts'")
        return self

    def segments(self) -> list[str]:
        return self.texts if self.texts is not None else [self.text]


class TranslateResponse(BaseModel):
    translations: list[str]
    target_lang: str
    source_lang: str | None
    model: str


class HealthResponse(BaseModel):
    status: str  # "ok" or "loading"
    model: str


api_key_header = APIKeyHeader(name="X-API-Key", auto_error=False)


def create_app(settings: Settings | None = None, http: httpx.AsyncClient | None = None) -> FastAPI:
    settings = settings or get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        own_http = http is None
        client = http or httpx.AsyncClient(
            base_url=settings.llm_url,
            timeout=httpx.Timeout(settings.llm_timeout_s, connect=5.0),
        )
        app.state.llm = LLMClient(client, settings.max_output_tokens)
        app.state.cache = LRUCache(settings.cache_size)
        app.state.slots = asyncio.Semaphore(max(1, settings.llm_parallel))
        try:
            yield
        finally:
            if own_http:
                await client.aclose()

    app = FastAPI(title="local-subs translation API", version="0.1.0", lifespan=lifespan)

    async def require_key(key: str | None = Security(api_key_header)) -> None:
        if settings.api_key and not (key and secrets.compare_digest(key, settings.api_key)):
            raise HTTPException(status_code=401, detail="missing or invalid X-API-Key")

    @app.get("/health", response_model=HealthResponse)
    async def health(request: Request):
        ready = await request.app.state.llm.ready()
        if not ready:
            raise HTTPException(status_code=503, detail="model is loading or llm service is down")
        return HealthResponse(status="ok", model=settings.model_name)

    @app.get("/languages", dependencies=[Depends(require_key)])
    async def languages():
        return {code: lang.name for code, lang in LANGUAGES.items()}

    @app.post("/translate", response_model=TranslateResponse, dependencies=[Depends(require_key)])
    async def translate(body: TranslateRequest, request: Request):
        target = resolve_language(body.target_lang)
        if target is None:
            raise HTTPException(422, f"unsupported target_lang '{body.target_lang}' (see /languages)")
        source = None
        if body.source_lang:
            source = resolve_language(body.source_lang)
            if source is None:
                raise HTTPException(422, f"unsupported source_lang '{body.source_lang}' (see /languages)")

        segments = body.segments()
        if len(segments) > settings.max_segments:
            raise HTTPException(413, f"too many segments (max {settings.max_segments})")
        if any(len(s) > settings.max_segment_chars for s in segments):
            raise HTTPException(413, f"a segment is longer than {settings.max_segment_chars} characters")
        if sum(len(s) for s in segments) > settings.max_total_chars:
            raise HTTPException(413, f"request is longer than {settings.max_total_chars} characters")

        state = request.app.state
        source_code = source.code if source else None

        async def translate_one(text: str) -> str:
            if not text.strip():
                return text
            key = (text, source_code, target.code)
            cached = state.cache.get(key)
            if cached is not None:
                return cached
            async with state.slots:
                result = await state.llm.complete(build_prompt(text, target, source))
            state.cache.set(key, result)
            return result

        # Translate each distinct segment once, then map back in the original order.
        unique = list(dict.fromkeys(segments))
        try:
            results = await asyncio.gather(*(translate_one(t) for t in unique))
        except LLMUnavailable as exc:
            raise HTTPException(503, f"translation model is not ready: {exc}") from exc
        except LLMError as exc:
            log.error("llm error: %s", exc)
            raise HTTPException(502, "translation model returned an error") from exc
        by_text = dict(zip(unique, results))

        return TranslateResponse(
            translations=[by_text[s] for s in segments],
            target_lang=target.code,
            source_lang=source_code,
            model=settings.model_name,
        )

    return app


app = create_app()
