from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict


class AddonSettings(BaseSettings):
    # Every setting is read from an ADDON_* environment variable, e.g. ADDON_API_KEY.
    model_config = SettingsConfigDict(env_prefix="ADDON_", env_file=".env", extra="ignore")

    # The translation API (the "api" service inside docker compose).
    api_url: str = "http://api:8000"
    api_key: str = ""

    # Where the source subtitles come from: the public OpenSubtitles Stremio addon.
    opensubs_url: str = "https://opensubtitles-v3.strem.io"
    # Source languages to translate from, in order of preference (ISO 639-2, comma separated).
    source_langs: str = "eng"
    # When none of those is on OpenSubtitles, translate from any other language the model
    # knows (the one with the most files). The track's label shows which language was used.
    source_fallback: bool = True

    data_dir: Path = Path("/data")
    port: int = 7000
    # "local-ip": HTTPS with the free *.local-ip.sh certificate (needed by Stremio on a LAN).
    # "off": plain HTTP, which Stremio accepts only on 127.0.0.1.
    tls: str = "local-ip"
    tls_cert_url: str = "https://local-ip.sh/server.pem"
    tls_key_url: str = "https://local-ip.sh/server.key"

    # Lines sent to the API per request; earlier lines are finished first. The API translates
    # them in groups of 8 with their neighbours as context, so 32 lines keep 4 groups busy.
    chunk_size: int = 32
    # Subtitle files translated at the same time.
    max_jobs: int = 2
    # How long a subtitle download waits for an unfinished translation before
    # returning what is done so far.
    sub_wait_s: float = 20.0

    @property
    def source_lang_list(self) -> list[str]:
        return [s.strip().lower() for s in self.source_langs.split(",") if s.strip()]


@lru_cache
def get_settings() -> AddonSettings:
    return AddonSettings()
