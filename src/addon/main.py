import asyncio
import html
import logging
import re
from contextlib import asynccontextmanager
from urllib.parse import quote

import httpx
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse, PlainTextResponse, RedirectResponse

from api.prompts import ISO639_2, LANGUAGES, Language, resolve_language

from . import tls
from .config import AddonSettings, get_settings
from .translator import Source, Translator, safe_id

log = logging.getLogger("addon")

VERSION = "0.1.0"
SRT_HEADERS = {"Cache-Control": "no-store"}
_CD_PART = re.compile(r"(?<![a-z])cd\s*[12](?!\d)", re.IGNORECASE)


def manifest(target: Language | None) -> dict:
    name = "Local Subs" + (f" ({target.name})" if target else "")
    data = {
        "id": "local.subs.translator" + (f".{target.code.lower()}" if target else ""),
        "version": VERSION,
        "name": name,
        "description": "Translates subtitles from OpenSubtitles with the translation model "
                       "running on your home server.",
        "resources": ["subtitles"],
        "types": ["movie", "series"],
        "idPrefixes": ["tt"],
        "catalogs": [],
        "behaviorHints": {"configurable": True, "configurationRequired": target is None},
    }
    return data


def create_app(
    settings: AddonSettings | None = None,
    api: httpx.AsyncClient | None = None,
    web: httpx.AsyncClient | None = None,
) -> FastAPI:
    settings = settings or get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        own = api is None
        api_client = api or httpx.AsyncClient(base_url=settings.api_url, timeout=httpx.Timeout(600, connect=5))
        web_client = web or httpx.AsyncClient(timeout=30, headers={"User-Agent": "local-subs"})
        app.state.translator = Translator(settings, api_client, web_client)
        refresh = asyncio.create_task(tls.refresh_loop(settings)) if tls.context else None
        try:
            yield
        finally:
            if refresh:
                refresh.cancel()
            if own:
                await api_client.aclose()
                await web_client.aclose()

    app = FastAPI(title="local-subs Stremio addon", version=VERSION, lifespan=lifespan, docs_url=None, redoc_url=None)
    # Stremio's web and desktop apps call addons from another origin.
    app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["GET"], allow_headers=["*"])

    def target_or_404(code: str) -> Language:
        lang = resolve_language(code)
        if lang is None:
            raise HTTPException(404, f"unsupported language '{code}'")
        return lang

    @app.get("/", include_in_schema=False)
    async def root():
        return RedirectResponse("/configure")

    @app.get("/health")
    async def health():
        return {"status": "ok"}

    @app.get("/manifest.json")
    async def base_manifest():
        return manifest(None)

    @app.get("/configure", response_class=HTMLResponse)
    @app.get("/{target}/configure", response_class=HTMLResponse)
    async def configure(request: Request, target: str = "he"):
        lang = resolve_language(target) or LANGUAGES["he"]
        return configure_page(request.url.netloc, lang)

    @app.get("/{target}/manifest.json")
    async def target_manifest(target: str):
        return manifest(target_or_404(target))

    @app.get("/{target}/subtitles/{type}/{video_id}.json")
    @app.get("/{target}/subtitles/{type}/{video_id}/{extra}.json")
    async def subtitles(request: Request, target: str, type: str, video_id: str, extra: str = ""):
        lang = target_or_404(target)
        # Forward the path as Stremio sent it (still URL-encoded) to OpenSubtitles.
        raw_path = request.scope.get("raw_path", b"").decode("latin-1")
        rest = raw_path.split("/subtitles/", 1)[1]
        sources = await find_sources(request.app.state.translator.web, settings, rest, lang)
        if not sources:
            return {"subtitles": [], "cacheMaxAge": 600}
        key = request.app.state.translator.start(lang, sources)
        base = f"{request.url.scheme}://{request.url.netloc}"
        return {
            "subtitles": [{
                "id": f"localsubs-{lang.code}-{key}",
                "url": f"{base}/{quote(lang.code)}/sub/{key}.srt",
                "lang": ISO639_2.get(lang.code, lang.code),
            }],
            "cacheMaxAge": 600,
        }

    @app.get("/{target}/sub/{key}.srt")
    async def subtitle_file(request: Request, target: str, key: str):
        lang = target_or_404(target)
        if not safe_id(key):
            raise HTTPException(404, "unknown subtitle")
        translator: Translator = request.app.state.translator
        if path := translator.cached(lang, key):
            return FileResponse(path, media_type="application/x-subrip", headers=SRT_HEADERS)
        job = translator.job(lang, key)
        if job is None:
            raise HTTPException(404, "unknown subtitle; play the video again to start translating it")
        try:
            await asyncio.wait_for(job.done.wait(), settings.sub_wait_s)
        except TimeoutError:
            pass
        if path := translator.cached(lang, key):
            return FileResponse(path, media_type="application/x-subrip", headers=SRT_HEADERS)
        if not job.cues:
            raise HTTPException(503 if not job.done.is_set() else 502,
                                job.failed or "the source subtitle is still downloading")
        return PlainTextResponse(job.render(), media_type="application/x-subrip", headers=SRT_HEADERS)

    return app


async def find_sources(web: httpx.AsyncClient, settings: AddonSettings, path: str, target: Language) -> list[Source]:
    """Subtitles that OpenSubtitles has for the video, best first: the preferred source
    languages in order, and within a language the ones matched by the video's hash first."""
    try:
        resp = await web.get(f"{settings.opensubs_url}/subtitles/{path}")
        resp.raise_for_status()
        found = resp.json().get("subtitles", [])
    except (httpx.HTTPError, ValueError) as exc:
        log.warning("OpenSubtitles lookup failed: %s", exc)
        return []
    preferred = [resolve_language(code) for code in settings.source_lang_list]
    ranks = {lang.code: n for n, lang in enumerate(preferred) if lang}
    sources = []
    for n, sub in enumerate(found):
        lang = resolve_language(str(sub.get("lang", "")))
        sub_id, url = str(sub.get("id", "")), sub.get("url")
        if lang is None or lang.code == target.code or lang.code not in ranks or not url or not safe_id(sub_id):
            continue
        hash_match = sub.get("m") == "h"
        # Files for one CD of a two-CD release cover only part of the movie.
        part_file = bool(_CD_PART.search(str(sub.get("subtitleFileName", ""))))
        sources.append(((ranks[lang.code], not hash_match, part_file, n), Source(sub_id, url, lang)))
    sources.sort(key=lambda item: item[0])
    return [s for _, s in sources[:3]]


def configure_page(host: str, selected: Language) -> str:
    options = "\n".join(
        f'<option value="{html.escape(code)}"{" selected" if code == selected.code else ""}>'
        f"{html.escape(lang.name)}</option>"
        for code, lang in sorted(LANGUAGES.items(), key=lambda item: item[1].name)
    )
    return CONFIGURE_HTML.replace("{{options}}", options).replace("{{host}}", html.escape(host))


CONFIGURE_HTML = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Local Subs: Stremio addon</title>
<style>
  :root { color-scheme: light dark; font-family: system-ui, sans-serif; }
  body { max-width: 34rem; margin: 3rem auto; padding: 0 1rem; line-height: 1.5; }
  select, button, input { font: inherit; padding: .5rem; width: 100%; box-sizing: border-box; margin: .25rem 0 1rem; }
  button { cursor: pointer; font-weight: 600; }
  .hint { opacity: .75; font-size: .9rem; }
</style>
</head>
<body>
<h1>Local Subs</h1>
<p>Translates subtitles from OpenSubtitles into your language with the translation model
running on your home server.</p>
<label for="lang">Translate subtitles into</label>
<select id="lang">{{options}}</select>
<button id="install">Install in Stremio</button>
<label for="url">Or paste this address into Stremio's addon search box</label>
<input id="url" readonly onclick="this.select()">
<p class="hint">After installing, start a movie or an episode and pick the subtitle in your
language. The first time, translation takes a few minutes; lines that are not translated yet
show in the original language. Select the subtitle again later to load the finished translation.</p>
<script>
  const host = "{{host}}";
  const lang = document.getElementById("lang");
  const url = document.getElementById("url");
  function update() { url.value = location.protocol + "//" + host + "/" + lang.value + "/manifest.json"; }
  lang.addEventListener("change", update);
  document.getElementById("install").addEventListener("click", () => {
    location.href = "stremio://" + host + "/" + lang.value + "/manifest.json";
  });
  update();
</script>
</body>
</html>
"""
