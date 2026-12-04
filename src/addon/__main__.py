"""Starts the addon: `python -m addon`. Serves HTTPS with the local-ip.sh certificate
when it can, plain HTTP otherwise."""

import logging

import uvicorn

from . import tls
from .config import get_settings


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="[addon] %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)
    log = logging.getLogger("addon")
    settings = get_settings()

    https = False
    if settings.tls == "local-ip":
        tls.download(settings)
        https = tls.available(settings)
        if not https:
            log.warning("no certificate: serving plain HTTP. Stremio will only accept the addon "
                        "at http://127.0.0.1 on this machine. Check that local-ip.sh is reachable.")

    cert_path, key_path = tls.paths(settings)
    config = uvicorn.Config(
        "addon.main:create_app",
        factory=True,
        host="0.0.0.0",
        port=settings.port,
        ssl_certfile=str(cert_path) if https else None,
        ssl_keyfile=str(key_path) if https else None,
        proxy_headers=False,
    )
    config.load()
    tls.context = config.ssl  # reloaded in place when the certificate is renewed
    uvicorn.Server(config).run()


if __name__ == "__main__":
    main()
