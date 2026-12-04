"""Docker health check: `python -m addon.healthcheck`. Tries HTTPS first, then HTTP."""

import ssl
import sys
import urllib.request

from .config import get_settings


def main() -> int:
    port = get_settings().port
    unverified = ssl._create_unverified_context()  # the certificate is for *.local-ip.sh, not localhost
    for url, ctx in ((f"https://localhost:{port}/health", unverified), (f"http://localhost:{port}/health", None)):
        try:
            with urllib.request.urlopen(url, context=ctx, timeout=4) as resp:
                if resp.status == 200:
                    return 0
        except OSError:
            continue
    return 1


if __name__ == "__main__":
    sys.exit(main())
