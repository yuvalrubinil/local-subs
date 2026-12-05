import json
import time

import httpx
import pytest
import respx
from fastapi.testclient import TestClient

from addon import install_config, srt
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
    return TestClient(create_app(settings, httpx.AsyncClient(), httpx.AsyncClient()))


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
        entry, french = r.json()["subtitles"]
        assert french["label"] == "French → Hebrew"
        # The hash-matched English file is preferred; Hebrew sources are skipped.
        assert entry["lang"] == "heb" and entry["id"] == "localsubs-he-333"
        assert entry["label"] == "English → Hebrew"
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
def test_one_track_per_source_language(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt5.json").mock(return_value=httpx.Response(200, json=opensubs_listing(
        sub("1", "fre"), sub("2", "spa"), sub("3", "spa", m="h"), sub("4", "heb"), sub("5", "xyz"), sub("6"),
    )))
    files = {i: respx.get(f"https://files.test/{i}").mock(
        return_value=httpx.Response(200, content=SOURCE_SRT.encode())) for i in "136"}
    api = fake_api(respx)
    with make_client(tmp_path) as client:
        tracks = client.get("/he/subtitles/movie/tt5.json").json()["subtitles"]
        # English (preferred) first, then the most common other language; Hebrew is skipped.
        assert [(t["id"], t["label"], t["lang"]) for t in tracks] == [
            ("localsubs-he-6", "English → Hebrew", "heb"),
            ("localsubs-he-3", "Spanish → Hebrew", "heb"),
            ("localsubs-he-1", "French → Hebrew", "heb"),
        ]
        wait_for_file(client, "/he/sub/6.srt")
        # Only the best track starts by itself; the others start when selected.
        assert files["6"].called and not files["3"].called and not files["1"].called
        wait_for_file(client, "/he/sub/3.srt")
    assert files["3"].called and not files["1"].called
    assert [json.loads(c.request.content)["source_lang"] for c in api.calls] == ["en", "es"]


@respx.mock
def test_preferred_order_beats_file_count(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt6.json").mock(return_value=httpx.Response(200, json=opensubs_listing(
        sub("1", "spa"), sub("2", "spa"), sub("3", "ger"),
    )))
    with make_client(tmp_path, source_langs="eng,ger") as client:
        tracks = client.get("/he/subtitles/movie/tt6.json").json()["subtitles"]
    assert [t["label"] for t in tracks] == ["German → Hebrew", "Spanish → Hebrew"]


@respx.mock
def test_no_sources(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt2.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("1", "spa")))
    )
    respx.get(f"{OPENSUBS}/subtitles/movie/tt3.json").mock(return_value=httpx.Response(500))
    respx.get(f"{OPENSUBS}/subtitles/movie/tt7.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("1", "heb")))
    )
    with make_client(tmp_path, source_fallback=False) as client:
        assert client.get("/he/subtitles/movie/tt2.json").json()["subtitles"] == []
    with make_client(tmp_path) as client:
        assert client.get("/he/subtitles/movie/tt3.json").json()["subtitles"] == []
        assert client.get("/he/subtitles/movie/tt7.json").json()["subtitles"] == []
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


REMOTE = "http://gpu-box:8080"


def test_install_config_round_trip():
    he = resolve_language("he")
    plain = install_config.InstallConfig(he)
    assert install_config.encode(plain) == "he"
    assert install_config.parse("heb") == plain
    full = install_config.InstallConfig(he, REMOTE, "secret")
    segment = install_config.encode(full)
    assert "/" not in segment and "=" not in segment
    assert install_config.parse(segment) == full
    # A trailing slash is dropped.
    assert install_config.parse(install_config.encode(install_config.InstallConfig(he, REMOTE + "/"))).api_url == REMOTE
    for bad in ("xx", "!!!", install_config.encode(install_config.InstallConfig(he, "file:///etc/passwd")),
                install_config.encode(install_config.InstallConfig(he, "gpu-box:8080"))):
        assert install_config.parse(bad) is None


@respx.mock
def test_custom_api_address_is_used_for_translation(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt5.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("888")))
    )
    respx.get("https://files.test/888").mock(return_value=httpx.Response(200, content=SOURCE_SRT.encode()))
    default_api = fake_api(respx)
    remote = respx.post(f"{REMOTE}/translate").mock(
        side_effect=lambda request: httpx.Response(
            200, json={"translations": [f"R[{t}]" for t in json.loads(request.content)["texts"]]}
        )
    )
    segment = install_config.encode(install_config.InstallConfig(resolve_language("he"), REMOTE, "k1"))
    with make_client(tmp_path, api_key="server-default-key") as client:
        manifest = client.get(f"/{segment}/manifest.json").json()
        [entry] = client.get(f"/{segment}/subtitles/movie/tt5.json").json()["subtitles"]
        assert entry["url"] == f"http://testserver/{segment}/sub/888.srt"
        text = wait_for_file(client, f"/{segment}/sub/888.srt")
    assert manifest["name"] == "Local Subs (Hebrew)" and "gpu-box:8080" in manifest["description"]
    assert "k1" not in json.dumps(manifest)
    assert not default_api.called and remote.called
    assert remote.calls[0].request.headers["X-API-Key"] == "k1"
    assert "R[Hello there.]" in text


@respx.mock
def test_default_key_is_not_sent_to_a_typed_in_address(tmp_path):
    respx.get(f"{OPENSUBS}/subtitles/movie/tt6.json").mock(
        return_value=httpx.Response(200, json=opensubs_listing(sub("999")))
    )
    respx.get("https://files.test/999").mock(return_value=httpx.Response(200, content=SOURCE_SRT.encode()))
    remote = respx.post(f"{REMOTE}/translate").mock(
        return_value=httpx.Response(200, json={"translations": ["x", "y", "z"]})
    )
    segment = install_config.encode(install_config.InstallConfig(resolve_language("he"), REMOTE))
    with make_client(tmp_path, api_key="server-default-key", chunk_size=3) as client:
        client.get(f"/{segment}/subtitles/movie/tt6.json")
        wait_for_file(client, f"/{segment}/sub/999.srt")
    assert "X-API-Key" not in remote.calls[0].request.headers


@respx.mock
def test_check_api(tmp_path):
    respx.get(f"{REMOTE}/health").mock(return_value=httpx.Response(200, json={"status": "ok", "model": "Hy-MT2"}))
    respx.get(f"{REMOTE}/languages").mock(
        side_effect=lambda r: httpx.Response(200 if r.headers.get("X-API-Key") == "good" else 401, json={})
    )
    respx.get(f"{API}/health").mock(return_value=httpx.Response(503))
    respx.get(f"{API}/languages").mock(return_value=httpx.Response(200, json={}))
    respx.get("http://down.test:8080/health").mock(side_effect=httpx.ConnectError("refused"))
    with make_client(tmp_path) as client:
        ok = client.get("/check", params={"api": REMOTE + "/", "key": "good"}).json()
        bad_key = client.get("/check", params={"api": REMOTE, "key": "nope"}).json()
        default = client.get("/check").json()
        down = client.get("/check", params={"api": "http://down.test:8080"}).json()
        invalid = client.get("/check", params={"api": "gpu-box"}).json()
    assert ok == {"ok": True, "message": "Connected: Hy-MT2 is ready."}
    assert bad_key["ok"] is False and "API key" in bad_key["message"]
    assert default["ok"] is True and "loading" in default["message"]
    assert down["ok"] is False and "Can't reach http://down.test:8080" in down["message"]
    assert invalid["ok"] is False


def test_configure_page_shows_saved_settings(tmp_path):
    segment = install_config.encode(
        install_config.InstallConfig(resolve_language("fr"), "http://x.test/</script>", "k")
    )
    with make_client(tmp_path) as client:
        page = client.get(f"/{segment}/configure").text
    assert '<option value="fr" selected>French</option>' in page
    assert "</script>\", " not in page and "x.test/\\u003c/script\\u003e" in page


def test_logo(tmp_path):
    with make_client(tmp_path) as client:
        logo = client.get("/logo.png")
        he = client.get("/he/manifest.json").json()
        page = client.get("/configure").text
    assert logo.status_code == 200 and logo.headers["content-type"] == "image/png"
    assert logo.content.startswith(b"\x89PNG")
    assert he["logo"] == "http://testserver/logo.png"
    assert 'href="/logo.png"' in page
