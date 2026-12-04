from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    # Where llama-server listens (the "llm" service inside docker compose).
    llm_url: str = "http://llm:8080"
    model_hf_file: str = "Hy-MT2-7B-Q4_K_M.gguf"

    # Empty means no authentication (fine on a home LAN).
    api_key: str = ""

    # Concurrent requests sent to llama-server; match its --parallel slots.
    llm_parallel: int = 4
    llm_timeout_s: float = 300.0
    max_output_tokens: int = 2048

    # Request limits.
    max_segments: int = 500
    max_segment_chars: int = 2000
    max_total_chars: int = 100_000

    # With "context": segments translated together in one request, and their total length.
    context_lines: int = 8
    context_chars: int = 1500
    # Segments before / after a line given as background when it is translated alone.
    context_before: int = 3
    context_after: int = 2

    # Number of translated segments kept in memory.
    cache_size: int = 20_000

    @property
    def model_name(self) -> str:
        return self.model_hf_file.removesuffix(".gguf")


@lru_cache
def get_settings() -> Settings:
    return Settings()
