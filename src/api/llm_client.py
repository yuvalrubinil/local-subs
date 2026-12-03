import httpx

from .prompts import SAMPLING


class LLMUnavailable(Exception):
    """llama-server is unreachable or still loading the model."""


class LLMError(Exception):
    """llama-server returned an error."""


class LLMClient:
    """Talks to llama-server's OpenAI-compatible chat endpoint."""

    def __init__(self, http: httpx.AsyncClient, max_output_tokens: int = 2048) -> None:
        self.http = http
        self.max_output_tokens = max_output_tokens

    async def complete(self, prompt: str) -> str:
        payload = {
            "messages": [{"role": "user", "content": prompt}],
            "max_tokens": self.max_output_tokens,
            "stream": False,
            **SAMPLING,
        }
        try:
            resp = await self.http.post("/v1/chat/completions", json=payload)
        except httpx.TransportError as exc:
            raise LLMUnavailable(str(exc)) from exc
        if resp.status_code == 503:
            raise LLMUnavailable("model is still loading")
        if resp.status_code != 200:
            raise LLMError(f"llama-server returned {resp.status_code}: {resp.text[:300]}")
        try:
            return resp.json()["choices"][0]["message"]["content"].strip()
        except (KeyError, IndexError, TypeError, ValueError) as exc:
            raise LLMError(f"unexpected llama-server response: {resp.text[:300]}") from exc

    async def ready(self) -> bool:
        try:
            resp = await self.http.get("/health", timeout=5.0)
        except httpx.TransportError:
            return False
        return resp.status_code == 200
