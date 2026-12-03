import json

import httpx
import pytest
import respx
from fastapi.testclient import TestClient

from api.config import Settings
from api.main import create_app
from api.prompts import build_prompt, resolve_language

LLM = "http://llm.test"


def make_client(**overrides) -> TestClient:
    settings = Settings(llm_url=LLM, _env_file=None, **overrides)
    http = httpx.AsyncClient(base_url=LLM)
    return TestClient(create_app(settings, http))


def fake_llm(mock: respx.MockRouter):
    """Echo the source text back, prefixed, so tests can check order."""

    def handler(request: httpx.Request) -> httpx.Response:
        prompt = json.loads(request.content)["messages"][0]["content"]
        source = prompt.split("\n\n", 1)[1]
        return httpx.Response(
            200, json={"choices": [{"message": {"content": f"  T({source})\n"}}]}
        )

    return mock.post("/v1/chat/completions").mock(side_effect=handler)


@respx.mock(base_url=LLM)
def test_translate_keeps_order_and_dedupes(respx_mock):
    route = fake_llm(respx_mock)
    with make_client() as client:
        r = client.post("/translate", json={"texts": ["a", "b", "a", "c"], "target_lang": "he"})
    assert r.status_code == 200
    body = r.json()
    assert body["translations"] == ["T(a)", "T(b)", "T(a)", "T(c)"]
    assert body["target_lang"] == "he"
    assert body["model"] == "Hy-MT2-7B-Q4_K_M"
    assert route.call_count == 3


@respx.mock(base_url=LLM)
def test_single_text_and_sampling_params(respx_mock):
    route = fake_llm(respx_mock)
    with make_client() as client:
        r = client.post("/translate", json={"text": "Hello", "target_lang": "heb"})
    assert r.json()["translations"] == ["T(Hello)"]
    payload = json.loads(route.calls[0].request.content)
    assert payload["top_k"] == 20 and payload["top_p"] == 0.6
    assert "into Hebrew" in payload["messages"][0]["content"]
    assert len(payload["messages"]) == 1  # no system prompt


@respx.mock(base_url=LLM)
def test_cache_skips_llm_on_repeat(respx_mock):
    route = fake_llm(respx_mock)
    with make_client() as client:
        for _ in range(2):
            client.post("/translate", json={"texts": ["x"], "target_lang": "he"})
        client.post("/translate", json={"texts": ["x"], "target_lang": "fr"})
    assert route.call_count == 2


@respx.mock(base_url=LLM)
def test_blank_segments_pass_through(respx_mock):
    route = fake_llm(respx_mock)
    with make_client() as client:
        r = client.post("/translate", json={"texts": ["", "  ", "hi"], "target_lang": "he"})
    assert r.json()["translations"] == ["", "  ", "T(hi)"]
    assert route.call_count == 1


def test_validation_errors():
    with make_client(max_segments=2, max_segment_chars=5) as client:
        assert client.post("/translate", json={"target_lang": "he"}).status_code == 422
        assert client.post(
            "/translate", json={"text": "a", "texts": ["a"], "target_lang": "he"}
        ).status_code == 422
        assert client.post("/translate", json={"text": "a", "target_lang": "xx"}).status_code == 422
        assert client.post(
            "/translate", json={"text": "a", "target_lang": "he", "source_lang": "xx"}
        ).status_code == 422
        assert client.post(
            "/translate", json={"texts": ["a", "b", "c"], "target_lang": "he"}
        ).status_code == 413
        assert client.post("/translate", json={"text": "toolong", "target_lang": "he"}).status_code == 413


@respx.mock(base_url=LLM)
def test_api_key(respx_mock):
    fake_llm(respx_mock)
    with make_client(api_key="secret") as client:
        req = {"text": "a", "target_lang": "he"}
        assert client.post("/translate", json=req).status_code == 401
        assert client.post("/translate", json=req, headers={"X-API-Key": "nope"}).status_code == 401
        assert client.post("/translate", json=req, headers={"X-API-Key": "secret"}).status_code == 200
        assert client.get("/languages").status_code == 401


@respx.mock(base_url=LLM)
def test_llm_loading_and_errors(respx_mock):
    route = respx_mock.post("/v1/chat/completions")
    with make_client() as client:
        route.mock(return_value=httpx.Response(503, json={"error": "loading"}))
        assert client.post("/translate", json={"text": "a", "target_lang": "he"}).status_code == 503
        route.mock(return_value=httpx.Response(500, text="boom"))
        assert client.post("/translate", json={"text": "b", "target_lang": "he"}).status_code == 502
        route.mock(side_effect=httpx.ConnectError("down"))
        assert client.post("/translate", json={"text": "c", "target_lang": "he"}).status_code == 503


@respx.mock(base_url=LLM)
def test_health(respx_mock):
    route = respx_mock.get("/health")
    with make_client() as client:
        route.mock(return_value=httpx.Response(200, json={"status": "ok"}))
        r = client.get("/health")
        assert r.status_code == 200 and r.json() == {"status": "ok", "model": "Hy-MT2-7B-Q4_K_M"}
        route.mock(return_value=httpx.Response(503))
        assert client.get("/health").status_code == 503


def test_languages_and_prompts():
    with make_client() as client:
        langs = client.get("/languages").json()
    assert langs["he"] == "Hebrew" and len(langs) == 38
    assert resolve_language("zh_TW").code == "zh-Hant"
    assert resolve_language("IW").code == "he"
    zh = build_prompt("Hello", resolve_language("zh"))
    assert zh.startswith("将以下文本翻译为中文") and zh.endswith("\n\nHello")
    from_zh = build_prompt("你好", resolve_language("en"), resolve_language("zh"))
    assert "英语" in from_zh
