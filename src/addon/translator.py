"""Background translation of whole subtitle files through the local API."""

import asyncio
import logging
import re
from collections import OrderedDict
from dataclasses import dataclass, field
from pathlib import Path

import httpx

from api.prompts import Language

from . import srt
from .config import AddonSettings

log = logging.getLogger("addon")

# Offered tracks remembered at most; older ones need the video to be played again.
MAX_OFFERED = 5000
_SAFE_ID = re.compile(r"^[A-Za-z0-9_-]{1,64}$")


def safe_id(value: str) -> bool:
    return bool(_SAFE_ID.match(value))


@dataclass
class Source:
    """A subtitle file from OpenSubtitles that can be translated."""

    id: str
    url: str
    lang: Language


@dataclass(frozen=True)
class Api:
    """Where a job's translations are sent."""

    url: str
    key: str = ""


@dataclass
class Job:
    key: str
    target: Language
    sources: list[Source]
    api: Api
    cues: list[srt.Cue] = field(default_factory=list)
    translated: list[list[str] | None] = field(default_factory=list)
    done: asyncio.Event = field(default_factory=asyncio.Event)
    failed: str | None = None

    @property
    def progress(self) -> int:
        if not self.cues:
            return 0
        return round(100 * sum(t is not None for t in self.translated) / len(self.cues))

    def render(self) -> str:
        """The subtitle file as far as it is translated; later cues keep their original text."""
        cues = []
        note_added = False
        for cue, lines in zip(self.cues, self.translated):
            if lines is None:
                lines = cue.lines
                if not note_added and not self.done.is_set():
                    lines = [f"[translating: {self.progress}% done, select the subtitle again later]", *lines]
                    note_added = True
            if lines:
                cues.append(srt.Cue(cue.start, cue.end, lines))
        return srt.render(cues)


class TranslationError(Exception):
    pass


class Translator:
    def __init__(self, settings: AddonSettings, api: httpx.AsyncClient, web: httpx.AsyncClient) -> None:
        self.settings = settings
        self.api = api
        self.web = web
        self.jobs: dict[str, Job] = {}
        # Tracks listed in Stremio but not selected yet: job id -> what to translate.
        self.offered: OrderedDict[str, tuple[list[Source], Api]] = OrderedDict()
        self.slots = asyncio.Semaphore(max(1, settings.max_jobs))
        self._tasks: set[asyncio.Task] = set()

    def path(self, target: Language, source_id: str) -> Path:
        return self.settings.data_dir / "subs" / target.code / f"{source_id}.srt"

    def cached(self, target: Language, source_id: str) -> Path | None:
        path = self.path(target, source_id)
        return path if path.is_file() else None

    def start(self, target: Language, sources: list[Source], api: Api) -> str:
        """Start translating the first usable source in the background. Returns the job key,
        which is the first source's id."""
        key = sources[0].id
        job_id = f"{target.code}/{key}"
        if self.cached(target, key) is None and job_id not in self.jobs:
            job = Job(key, target, sources, api)
            self.jobs[job_id] = job
            task = asyncio.create_task(self._run(job_id, job))
            self._tasks.add(task)
            task.add_done_callback(self._tasks.discard)
        return key

    def offer(self, target: Language, sources: list[Source], api: Api) -> str:
        """Remember a track that starts translating only when it is selected. Returns its key."""
        key = sources[0].id
        job_id = f"{target.code}/{key}"
        self.offered[job_id] = (sources, api)
        self.offered.move_to_end(job_id)
        while len(self.offered) > MAX_OFFERED:
            self.offered.popitem(last=False)
        return key

    def start_offered(self, target: Language, key: str) -> Job | None:
        """Start an offered track, if it was offered; returns its job."""
        offered = self.offered.get(f"{target.code}/{key}")
        if offered is None:
            return None
        self.start(target, *offered)
        return self.job(target, key)

    async def close(self) -> None:
        """Stop running translations; finished files are already on disk."""
        for task in list(self._tasks):
            task.cancel()
        await asyncio.gather(*self._tasks, return_exceptions=True)

    def job(self, target: Language, key: str) -> Job | None:
        return self.jobs.get(f"{target.code}/{key}")

    async def _run(self, job_id: str, job: Job) -> None:
        try:
            async with self.slots:
                source = await self._load(job)
                log.info("translating %s (%s, %d lines) into %s",
                         source.id, source.lang.code, len(job.cues), job.target.code)
                await self._translate(job, source)
            path = self.path(job.target, job.key)
            path.parent.mkdir(parents=True, exist_ok=True)
            tmp = path.with_suffix(".tmp")
            tmp.write_text(job.render(), encoding="utf-8")
            tmp.replace(path)
            log.info("finished %s", job_id)
            del self.jobs[job_id]  # served from disk from now on
        except Exception as exc:  # keep the partial result; a later request starts again
            job.failed = str(exc) or type(exc).__name__
            log.error("translation %s failed: %s", job_id, job.failed)
            asyncio.get_running_loop().call_later(60, self.jobs.pop, job_id, None)
        finally:
            job.done.set()

    async def _load(self, job: Job) -> Source:
        """Download the first source that is a readable SRT file."""
        for source in job.sources:
            try:
                resp = await self.web.get(source.url, follow_redirects=True)
                resp.raise_for_status()
            except httpx.HTTPError as exc:
                log.warning("could not download subtitle %s: %s", source.id, exc)
                continue
            cues = srt.parse(srt.decode(resp.content))
            if cues:
                job.cues = cues
                job.translated = [None] * len(cues)
                return source
            log.warning("subtitle %s is not a readable SRT file", source.id)
        raise TranslationError("no source subtitle could be downloaded")

    async def _translate(self, job: Job, source: Source) -> None:
        texts = [srt.source_text(c) for c in job.cues]
        for i, (cue, text) in enumerate(zip(job.cues, texts)):
            if not text:
                job.translated[i] = []
        todo = [i for i, text in enumerate(texts) if text]
        size = max(1, self.settings.chunk_size)
        for start in range(0, len(todo), size):
            chunk = todo[start : start + size]
            results = await self._call_api(job.api, [texts[i] for i in chunk], source.lang, job.target)
            for i, result in zip(chunk, results):
                job.translated[i] = srt.translated_lines(job.cues[i], result, job.target.code)

    async def _call_api(self, api: Api, texts: list[str], source: Language, target: Language) -> list[str]:
        body = {"texts": texts, "target_lang": target.code, "source_lang": source.code, "context": True}
        headers = {"X-API-Key": api.key} if api.key else {}
        delay = 5.0
        for attempt in range(6):
            try:
                resp = await self.api.post(f"{api.url}/translate", json=body, headers=headers)
            except httpx.TransportError as exc:
                error = f"translation API unreachable: {exc}"
            else:
                if resp.status_code == 200:
                    return resp.json()["translations"]
                error = f"translation API returned {resp.status_code}: {resp.text[:200]}"
                if resp.status_code not in (502, 503):  # not worth retrying
                    raise TranslationError(error)
            log.warning("%s (retrying in %.0fs)", error, delay)
            await asyncio.sleep(delay)
            delay = min(delay * 2, 60)
        raise TranslationError(error)
