"""The settings of one Stremio install, carried in the first segment of the addon's URLs.

The segment is either a bare language code (`he`) or base64url-encoded JSON:
{"lang": "he", "api": "http://192.168.1.10:8080", "key": "..."}
"""

import base64
import binascii
import json
from dataclasses import dataclass
from urllib.parse import urlsplit

from api.prompts import Language, resolve_language


@dataclass(frozen=True)
class InstallConfig:
    lang: Language
    api_url: str | None = None  # None: the addon's own default API
    api_key: str | None = None


def clean_api_url(value: str) -> str | None:
    """The URL without a trailing slash, or None if it is not an http(s) address with a host."""
    value = value.strip()
    try:
        parts = urlsplit(value)
    except ValueError:
        return None
    if parts.scheme not in ("http", "https") or not parts.hostname or parts.query or parts.fragment:
        return None
    return value.rstrip("/")


def parse(segment: str) -> InstallConfig | None:
    if lang := resolve_language(segment):
        return InstallConfig(lang)
    try:
        data = json.loads(base64.urlsafe_b64decode(segment + "=" * (-len(segment) % 4)))
    except (binascii.Error, ValueError):
        return None
    if not isinstance(data, dict) or not isinstance(data.get("lang"), str):
        return None
    lang = resolve_language(data["lang"])
    api, key = data.get("api") or None, data.get("key") or None
    if lang is None or (api is not None and not isinstance(api, str)) or (key is not None and not isinstance(key, str)):
        return None
    if api is not None and (api := clean_api_url(api)) is None:
        return None
    return InstallConfig(lang, api, key)


def encode(config: InstallConfig) -> str:
    if config.api_url is None and config.api_key is None:
        return config.lang.code
    data = {"lang": config.lang.code}
    if config.api_url:
        data["api"] = config.api_url
    if config.api_key:
        data["key"] = config.api_key
    raw = json.dumps(data, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")
