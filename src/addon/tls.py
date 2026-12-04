"""HTTPS for the LAN with the public *.local-ip.sh certificate.

Stremio installs addons only over HTTPS (except on 127.0.0.1). local-ip.sh is a public DNS
service: 192-168-1-10.local-ip.sh resolves to 192.168.1.10, and it publishes a valid
wildcard certificate for *.local-ip.sh. The certificate's key is public, so this is only
meant for a trusted home network. The certificate is renewed about every 2 months, so it
is downloaded again twice a day and reloaded without a restart.
"""

import asyncio
import logging
import ssl
from pathlib import Path

import httpx

from .config import AddonSettings

log = logging.getLogger("addon")

# The server's SSL context once HTTPS is on; new connections use the reloaded certificate.
context: ssl.SSLContext | None = None

REFRESH_S = 12 * 3600


def paths(settings: AddonSettings) -> tuple[Path, Path]:
    folder = settings.data_dir / "tls"
    return folder / "cert.pem", folder / "key.pem"


def download(settings: AddonSettings) -> bool:
    """Fetch the certificate and key. Returns True if the files on disk changed."""
    cert_path, key_path = paths(settings)
    try:
        cert = httpx.get(settings.tls_cert_url, timeout=30).raise_for_status().content
        key = httpx.get(settings.tls_key_url, timeout=30).raise_for_status().content
    except httpx.HTTPError as exc:
        log.warning("could not download the local-ip.sh certificate: %s", exc)
        return False
    if b"BEGIN CERTIFICATE" not in cert or b"PRIVATE KEY" not in key:
        log.warning("the local-ip.sh certificate download is not a certificate")
        return False
    if cert_path.is_file() and key_path.is_file() and cert_path.read_bytes() == cert and key_path.read_bytes() == key:
        return False
    cert_path.parent.mkdir(parents=True, exist_ok=True)
    key_path.write_bytes(key)
    key_path.chmod(0o600)
    cert_path.write_bytes(cert)
    return True


def available(settings: AddonSettings) -> bool:
    cert_path, key_path = paths(settings)
    return cert_path.is_file() and key_path.is_file()


async def refresh_loop(settings: AddonSettings) -> None:
    while True:
        await asyncio.sleep(REFRESH_S)
        if await asyncio.to_thread(download, settings) and context is not None:
            cert_path, key_path = paths(settings)
            context.load_cert_chain(cert_path, key_path)
            log.info("loaded the renewed local-ip.sh certificate")
