import asyncio
import html
import json
import logging
import re
from collections import Counter
from contextlib import asynccontextmanager
from pathlib import Path
from urllib.parse import quote, urlsplit

import httpx
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse, PlainTextResponse, RedirectResponse

from api.prompts import ISO639_2, LANGUAGES, Language, resolve_language

from . import install_config, tls
from .config import AddonSettings, get_settings
from .install_config import InstallConfig
from .translator import Api, Source, Translator, safe_id

log = logging.getLogger("addon")

VERSION = "0.1.0"
LOGO = Path(__file__).parent / "static" / "logo.png"
SRT_HEADERS = {"Cache-Control": "no-store"}
_CD_PART = re.compile(r"(?<![a-z])cd\s*[12](?!\d)", re.IGNORECASE)


def manifest(config: InstallConfig | None, base_url: str) -> dict:
    target = config.lang if config else None
    description = ("Translates subtitles from OpenSubtitles with the translation model "
                   "running on your home server, from each language OpenSubtitles has "
                   "(English first).")
    if config and config.api_url:
        description += f" Translation API: {urlsplit(config.api_url).netloc}."
    return {
        "id": "local.subs.translator" + (f".{target.code.lower()}" if target else ""),
        "version": VERSION,
        "name": "Local Subs" + (f" ({target.name})" if target else ""),
        "description": description,
        "resources": ["subtitles"],
        "types": ["movie", "series"],
        "idPrefixes": ["tt"],
        "catalogs": [],
        "logo": f"{base_url}/logo.png",
        "behaviorHints": {"configurable": True, "configurationRequired": target is None},
    }


def create_app(
    settings: AddonSettings | None = None,
    api: httpx.AsyncClient | None = None,
    web: httpx.AsyncClient | None = None,
) -> FastAPI:
    settings = settings or get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        own = api is None
        api_client = api or httpx.AsyncClient(timeout=httpx.Timeout(600, connect=5))
        web_client = web or httpx.AsyncClient(timeout=30, headers={"User-Agent": "local-subs"})
        app.state.translator = Translator(settings, api_client, web_client)
        refresh = asyncio.create_task(tls.refresh_loop(settings)) if tls.context else None
        try:
            yield
        finally:
            if refresh:
                refresh.cancel()
            await app.state.translator.close()
            if own:
                await api_client.aclose()
                await web_client.aclose()

    app = FastAPI(title="local-subs Stremio addon", version=VERSION, lifespan=lifespan, docs_url=None, redoc_url=None)
    # Stremio's web and desktop apps call addons from another origin.
    app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["GET"], allow_headers=["*"])

    def config_or_404(segment: str) -> InstallConfig:
        config = install_config.parse(segment)
        if config is None:
            raise HTTPException(404, "unsupported language or invalid addon settings in the address")
        return config

    def api_for(config: InstallConfig) -> Api:
        """The install's own API, or the addon's default. The default key is never sent
        to an address the user typed in."""
        if config.api_url:
            return Api(config.api_url, config.api_key or "")
        return Api(settings.api_url.rstrip("/"), config.api_key or settings.api_key)

    @app.get("/", include_in_schema=False)
    async def root():
        return RedirectResponse("/configure")

    @app.get("/health")
    async def health():
        return {"status": "ok"}

    def base_url(request: Request) -> str:
        return f"{request.url.scheme}://{request.url.netloc}"

    @app.get("/logo.png", include_in_schema=False)
    async def logo():
        return FileResponse(LOGO, media_type="image/png", headers={"Cache-Control": "public, max-age=86400"})

    @app.get("/manifest.json")
    async def base_manifest(request: Request):
        return manifest(None, base_url(request))

    @app.get("/configure", response_class=HTMLResponse)
    @app.get("/{config}/configure", response_class=HTMLResponse)
    async def configure(request: Request, config: str = "he"):
        current = install_config.parse(config) or InstallConfig(LANGUAGES["he"])
        return configure_page(request.url.netloc, current)

    @app.get("/check")
    async def check(request: Request, api: str = "", key: str = ""):
        """Test an API address from the addon's side, which is where translations are sent from."""
        if api.strip():
            url = install_config.clean_api_url(api)
            if url is None:
                return {"ok": False, "message": "Enter an address like http://192.168.1.10:8080"}
            target = Api(url, key)
        else:
            target = api_for(InstallConfig(LANGUAGES["he"], None, key or None))
        return await check_api(request.app.state.translator.api, target)

    @app.get("/{config}/manifest.json")
    async def config_manifest(request: Request, config: str):
        return manifest(config_or_404(config), base_url(request))

    @app.get("/{config}/subtitles/{type}/{video_id}.json")
    @app.get("/{config}/subtitles/{type}/{video_id}/{extra}.json")
    async def subtitles(request: Request, config: str, type: str, video_id: str, extra: str = ""):
        cfg = config_or_404(config)
        lang = cfg.lang
        # Forward the path as Stremio sent it (still URL-encoded) to OpenSubtitles.
        raw_path = request.scope.get("raw_path", b"").decode("latin-1")
        rest = raw_path.split("/subtitles/", 1)[1]
        translator: Translator = request.app.state.translator
        groups = await find_sources(translator.web, settings, rest, lang)
        base = f"{request.url.scheme}://{request.url.netloc}"
        subtitles = []
        for n, sources in enumerate(groups):
            # The best track starts translating now; the others when they are selected.
            if n == 0:
                key = translator.start(lang, sources, api_for(cfg))
            else:
                key = translator.offer(lang, sources, api_for(cfg))
            subtitles.append({
                "id": f"localsubs-{lang.code}-{key}",
                "url": f"{base}/{quote(config, safe='')}/sub/{key}.srt",
                "lang": ISO639_2.get(lang.code, lang.code),
                # Shown in the subtitle picker, so viewers can see which language it came from.
                "label": f"{sources[0].lang.name} → {lang.name}",
            })
        return {"subtitles": subtitles, "cacheMaxAge": 600}

    @app.get("/{config}/sub/{key}.srt")
    async def subtitle_file(request: Request, config: str, key: str):
        lang = config_or_404(config).lang
        if not safe_id(key):
            raise HTTPException(404, "unknown subtitle")
        translator: Translator = request.app.state.translator
        if path := translator.cached(lang, key):
            return FileResponse(path, media_type="application/x-subrip", headers=SRT_HEADERS)
        job = translator.job(lang, key) or translator.start_offered(lang, key)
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


async def check_api(client: httpx.AsyncClient, api: Api) -> dict:
    headers = {"X-API-Key": api.key} if api.key else {}
    try:
        health = await client.get(f"{api.url}/health", timeout=10)
        languages = await client.get(f"{api.url}/languages", headers=headers, timeout=10)
    except httpx.HTTPError as exc:
        return {"ok": False, "message": f"Can't reach {api.url}: {exc or type(exc).__name__}. "
                                        "Check the address, and that your network or VPN is connected."}
    if languages.status_code == 401:
        return {"ok": False, "message": "The API needs an API key, or the key is wrong."}
    if languages.status_code != 200 or health.status_code not in (200, 503):
        return {"ok": False, "message": f"{api.url} doesn't look like the translation API "
                                        f"(HTTP {languages.status_code})."}
    if health.status_code == 503:
        return {"ok": True, "message": "Connected. The model is still loading; translations start when it's ready."}
    try:
        model = health.json().get("model", "the model")
    except ValueError:
        model = "the model"
    return {"ok": True, "message": f"Connected: {model} is ready."}


async def find_sources(web: httpx.AsyncClient, settings: AddonSettings, path: str,
                       target: Language) -> list[list[Source]]:
    """Subtitles that OpenSubtitles has for the video, one group per source language,
    best language first: the preferred source languages in order, then (if fallback is on)
    the other languages the model knows, the ones with the most files first. Within a
    group, the files matched by the video's hash come first."""
    try:
        resp = await web.get(f"{settings.opensubs_url}/subtitles/{path}")
        resp.raise_for_status()
        found = resp.json().get("subtitles", [])
    except (httpx.HTTPError, ValueError) as exc:
        log.warning("OpenSubtitles lookup failed: %s", exc)
        return []
    preferred = [resolve_language(code) for code in settings.source_lang_list]
    ranks = {}
    for lang in preferred:
        if lang:
            ranks.setdefault(lang.code, len(ranks))
    candidates = []
    for n, sub in enumerate(found):
        lang = resolve_language(str(sub.get("lang", "")))
        sub_id, url = str(sub.get("id", "")), sub.get("url")
        if lang is None or lang.code == target.code or not url or not safe_id(sub_id):
            continue
        if lang.code not in ranks and not settings.source_fallback:
            continue
        hash_match = sub.get("m") == "h"
        # Files for one CD of a two-CD release cover only part of the movie.
        part_file = bool(_CD_PART.search(str(sub.get("subtitleFileName", ""))))
        candidates.append(((not hash_match, part_file, n), Source(sub_id, url, lang)))
    counts = Counter(source.lang.code for _, source in candidates)
    first_seen = {}
    for n, (_, source) in enumerate(candidates):
        first_seen.setdefault(source.lang.code, n)

    def language_rank(code: str) -> tuple:
        if code in ranks:
            return (0, ranks[code])
        return (1, -counts[code], first_seen[code])

    groups = []
    for code in sorted(counts, key=language_rank):
        sources = sorted((c for c in candidates if c[1].lang.code == code), key=lambda item: item[0])
        groups.append([s for _, s in sources[:3]])
    return groups


def configure_page(host: str, current: InstallConfig) -> str:
    options = "\n".join(
        f'<option value="{html.escape(code)}"{" selected" if code == current.lang.code else ""}>'
        f"{html.escape(lang.name)}</option>"
        for code, lang in sorted(LANGUAGES.items(), key=lambda item: item[1].name)
    )
    initial = json.dumps({"host": host, "api": current.api_url or "", "key": current.api_key or ""})
    # Safe inside <script>: no "</script>" or HTML comment can be formed.
    initial = initial.replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")
    return CONFIGURE_HTML.replace("{{options}}", options).replace("{{initial}}", initial)


CONFIGURE_HTML = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Local Subs: Stremio addon</title>
<link rel="icon" type="image/png" href="/logo.png">
<style>
  :root {
    color-scheme: dark;
    --bg: #0b1120; --card: #111a2e; --field: #0f172a; --border: #263450;
    --text: #e2e8f0; --muted: #94a3b8; --teal: #5eead4; --amber: #fbbf24;
    font-family: system-ui, -apple-system, "Segoe UI", sans-serif;
  }
  body {
    margin: 0; min-height: 100vh; color: var(--text); line-height: 1.5;
    background: radial-gradient(ellipse at top, #1e293b 0%, var(--bg) 60%) fixed;
  }
  main {
    max-width: 34rem; margin: 3rem auto; padding: 2rem; background: var(--card);
    border: 1px solid var(--border); border-radius: 18px; box-shadow: 0 20px 50px #0008;
  }
  h1 { display: flex; align-items: center; gap: .75rem; margin: 0 0 .5rem; }
  label, summary { font-weight: 600; }
  select, button, input {
    font: inherit; padding: .6rem .75rem; width: 100%; box-sizing: border-box; margin: .35rem 0 1rem;
    color: var(--text); background: var(--field); border: 1px solid var(--border); border-radius: 10px;
  }
  select:focus, input:focus { outline: 2px solid var(--teal); outline-offset: 1px; border-color: transparent; }
  input::placeholder { color: #64748b; }
  button { cursor: pointer; font-weight: 600; }
  button:hover { border-color: var(--teal); }
  #install { background: linear-gradient(#fcd34d, #f59e0b); color: #1c1917; border: 0; font-size: 1.05rem; }
  #install:hover { filter: brightness(1.08); }
  #url { color: var(--teal); }
  .row { display: flex; gap: .5rem; align-items: start; }
  .row input { flex: 1; }
  .row button { width: auto; white-space: nowrap; }
  .hint { color: var(--muted); font-size: .9rem; }
  code { color: var(--teal); }
  #status { margin: -.5rem 0 1rem; font-size: .9rem; min-height: 1.4em; }
  #status.ok { color: #4ade80; } #status.bad { color: #f87171; }
  details { margin-bottom: 1rem; }
  summary { cursor: pointer; }
</style>
</head>
<body>
<main>
<h1><img src="/logo.png" alt="" width="48" height="48"> Local Subs</h1>
<p>Translates subtitles from OpenSubtitles into your language with the translation model
running on your home server.</p>

<label for="lang">Translate subtitles into</label>
<select id="lang">{{options}}</select>

<label for="api">Translation API address</label>
<div class="row">
  <input id="api" placeholder="Leave empty to use this server's API" autocomplete="off" spellcheck="false">
  <button id="test" type="button">Test connection</button>
</div>
<div id="status"></div>
<p class="hint">Leave it empty when the addon and the API run on the same computer, which is the
usual setup. Fill it in only if the API runs on another computer: enter the address at which
<em>the addon's computer</em> reaches it, for example <code>http://192.168.1.10:8080</code>.</p>

<details>
<summary>API key (only if the API has one)</summary>
<input id="key" type="password" placeholder="X-API-Key" autocomplete="off">
</details>

<button id="install">Install in Stremio</button>
<label for="url">Or paste this address into Stremio's addon search box</label>
<input id="url" readonly onclick="this.select()">
<p class="hint">After installing, start a movie or an episode and pick the subtitle in your
language. The first time, translation takes a few minutes; lines that are not translated yet
show in the original language. Select the subtitle again later to load the finished translation.</p>
</main>
<script>
  const initial = {{initial}};
  const $ = (id) => document.getElementById(id);
  $("api").value = initial.api;
  $("key").value = initial.key;
  if (initial.key) $("key").closest("details").open = true;

  function b64url(text) {
    const bytes = new TextEncoder().encode(text);
    let bin = "";
    bytes.forEach((b) => { bin += String.fromCharCode(b); });
    return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  }
  function segment() {
    const api = $("api").value.trim().replace(/\/+$/, ""), key = $("key").value.trim();
    if (!api && !key) return $("lang").value;
    const data = { lang: $("lang").value };
    if (api) data.api = api;
    if (key) data.key = key;
    return b64url(JSON.stringify(data));
  }
  function manifestPath() { return initial.host + "/" + segment() + "/manifest.json"; }
  function update() { $("url").value = location.protocol + "//" + manifestPath(); }
  ["lang", "api", "key"].forEach((id) => $(id).addEventListener("input", update));

  $("test").addEventListener("click", async () => {
    const status = $("status");
    status.className = ""; status.textContent = "Testing...";
    const query = new URLSearchParams({ api: $("api").value.trim(), key: $("key").value.trim() });
    try {
      const result = await (await fetch("/check?" + query)).json();
      status.className = result.ok ? "ok" : "bad";
      status.textContent = result.message;
    } catch (err) {
      status.className = "bad"; status.textContent = "The addon did not answer: " + err;
    }
  });
  $("install").addEventListener("click", () => { location.href = "stremio://" + manifestPath(); });
  update();
</script>
</body>
</html>
"""
