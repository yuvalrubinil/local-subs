import json
import time

import httpx
import pytest
import respx
from fastapi.testclient import TestClient

from addon import srt
from addon.config import AddonSettings
from addon.main import create_app
from api.prompts import resolve_language

API = "http://api.test"
OPENSUBS = "https://opensubs.test"

SOURCE_SRT = (
    "﻿1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>Hello there.</i>\r\n\r\n"
    "2\r\n00:00:03,000 --> 00:00:04,000\r\n- Who are you?\r\n- A friend.\r\n\r\n"
    "3\r\n00:00:05,000 --> 00:00:06,000\r\n{\\an8}How are\r\nyou today?\r\n\r\n"
    "4\r\n00:00:07,000 --> 00:00:08,000\r\n<b></b>\r\n"
)


def opensubs_listing(*subs: dict) -> dict:
    return {"subtitles": list(subs)}


def sub(id: str, lang: str = "eng", m: str = "i") -> dict:
    return {"id": id, "url": f"https://files.test/{id}", "lang": lang, "m": m}


def make_client(tmp_path, **overrides) -> TestClient:
    options = dict(api_url=API, opensubs_url=OPENSUBS, data_dir=tmp_path, tls="off", sub_wait_s=5)
    settings = AddonSettings(_env_file=None, **(options | overrides))
    return TestClient(create_app(settings, httpx.AsyncClient(base_url=API), httpx.AsyncClient()))


def fake_api(mock: respx.MockRouter):
    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        return httpx.Response(200, json={"translations": [f"T[{t}]" for t in body["texts"]]})

    return mock.post(f"{API}/translate").mock(side_effect=handler)


def wait_for_file(client: TestClient, url: str) -> str:
    for _ in range(50):
        r = client.get(url)
        if r.status_code == 200 and "translating:" not in r.text:
            return r.text
        time.sleep(0.05)
    raise AssertionError(f"translation did not finish: {r.status_code} {r.text}")


def test_manifests(tmp_path):
    with make_client(tmp_path) as client:
        base = client.get("/manifest.json").json()
        he = client.get("/heb/manifest.json").json()
        assert client.get("/xx/manifest.json").status_code == 404
        page = client.get("/configure")
    assert base["behaviorHints"]["configurationRequired"] is True
    assert he["resources"] == ["subtitles"] and he["idPrefixes"] == ["tt"]
    assert he["name"] == "Local Subs (Hebrew)" and he["behaviorHints"]["configurationRequired"] is False
    assert page.status_code == 200 and '<option value="he" selected>Hebrew</option>' in page.text


@respx.mock
def test_subtitles_translates_whole_file(tmp_path):
    lookup = respx.get(
        f"{OPENSUBS}/subtitles/series/tt0903747:1:2/videoHash=abc&filename=Some%20File.mkv.json"
    ).mock(return_value=httpx.Response(200, json=opensubs_listing(
        sub("111", "fre"), sub("222"), sub("333", m="h"), sub("444", "heb"),
    )))
    files = respx.get("https://files.test/333").mock(return_value=httpx.Response(200, content=SOURCE_SRT.encode()))
    api = fake_api(respx)

    with make_client(tmp_path, chunk_size=2) as client:
        r = client.get("/he/subtitles/series/tt0903747:1:2/videoHash=abc&filename=Some%20File.mkv.json")
        assert r.status_code == 200 and lookup.called
        [entry] = r.json()["subtitles"]
        # The hash-matched English file is preferred; French and Hebrew sources are skipped.
        assert entry["lang"] == "heb" and entry["id"] == "localsubs-he-333"
        assert entry["url"] == "http://testserver/he/sub/333.srt"
        text = wait_for_file(client, "/he/sub/333.srt")

    assert files.call_count == 1
    assert api.call_count == 2  # 3 cues with text, 2 per request
    sent = json.loads(api.calls[0].request.content)
    assert sent["source_lang"] == "en" and sent["target_lang"] == "he"
    assert sent["texts"] == ["Hello there.", "- Who are you?\n- A friend."]
    cues = srt.parse(text)
    assert [c.start for c in cues] == ["00:00:01,000", "00:00:03,000", "00:00:05,000"]
    assert cues[0].lines == ["<i>‫T[Hello there.]</i>"]
    assert cues[2].lines == ["‫T[How are you today?]"]
    assert (tmp_path / "subs" / "he" / "333.srt").is_file()


@respx.mock
def test_finished_file_is_served_from_disk(tmp_path):
    path = tmp_path / "subs" / "fr" / "555.srt"
    path.parent.mkdir(parents=True)
    path.write_text("1\n00:00:01,000 --> 00:00:02,000\nBonjour\n", encoding="utf-8")
    respx.get(f"{OPENSUBS}/subtitles/movie/tt1.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("555")))
    )
    api = fake_api(respx)
    with make_client(tmp_path) as client:
        assert client.get("/fr/subtitles/movie/tt1.json").json()["subtitles"][0]["lang"] == "fre"
        r = client.get("/fr/sub/555.srt")
    assert r.status_code == 200 and "Bonjour" in r.text
    assert not api.called


@respx.mock
def test_no_sources(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt2.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("1", "spa")))
    )
    respx.get(f"{OPENSUBS}/subtitles/movie/tt3.json").mock(return_value=httpx.Response(500))
    with make_client(tmp_path) as client:
        assert client.get("/he/subtitles/movie/tt2.json").json()["subtitles"] == []
        assert client.get("/he/subtitles/movie/tt3.json").json()["subtitles"] == []
        assert client.get("/he/sub/999.srt").status_code == 404
        assert client.get("/he/sub/..%2Fx.srt").status_code == 404


@respx.mock
def test_partial_result_while_translating(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt4.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("777")))
    )
    respx.get("https://files.test/777").mock(return_value=httpx.Response(200, content=SOURCE_SRT.encode()))
    respx.post(f"{API}/translate").mock(return_value=httpx.Response(400, text="bad request"))
    with make_client(tmp_path, sub_wait_s=0.5) as client:
        client.get("/he/subtitles/movie/tt4.json")
        r = client.get("/he/sub/777.srt")
    # The API refused, so the file keeps the original lines.
    assert r.status_code == 200
    assert "Hello there." in r.text and "T[" not in r.text


def test_srt_helpers():
    cues = srt.parse("1\n00:00:01.5 --> 00:00:02,000\nline\n\nnot a cue\n\n2\n00:00:03,000 --> 00:00:04,000\n")
    assert [(c.start, c.lines) for c in cues] == [("00:00:01,5", ["line"]), ("00:00:03,000", [])]
    long = srt.translated_lines(srt.Cue("a", "b", ["x"]), "one two three four five six seven eight nine ten eleven", "fr")
    assert len(long) == 2 and all(len(l) <= 42 for l in long)
    assert srt.decode("café".encode("cp1252")) == "café"
    assert resolve_language("pob").code == "pt"
