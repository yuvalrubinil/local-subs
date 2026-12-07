#!/usr/bin/env bash
# Sets this computer up for local-subs. It starts the installer for this system:
# linux/setup.sh on Linux, windows/setup.ps1 on Windows (Git Bash, MSYS2, Cygwin).
#
#   ./setup.sh                    ask and install
#   ./setup.sh --setup b          choose the setup: a (one computer), b (home server),
#                                 c (home server, used from anywhere through a VPN)
#   ./setup.sh --yes              accept the default answers
#   ./setup.sh --dry-run          only show what it would do
set -euo pipefail
cd "$(dirname "$0")"

case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        # The Windows installer runs local-subs without Docker, which can't use AMD or
        # Intel GPUs on Windows.
        args=()
        while [ $# -gt 0 ]; do
            case "$1" in
                --setup) args+=(-Setup "${2:-}"); shift ;;
                --yes|-y) args+=(-Yes) ;;
                --dry-run) args+=(-DryRun) ;;
                *) args+=("$1") ;;
            esac
            shift
        done
        exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$PWD/windows/setup.ps1")" "${args[@]}" ;;
esac
if grep -qi microsoft /proc/version 2>/dev/null; then
    echo "ERROR: this is WSL. Run setup.cmd from Windows instead (in File Explorer or a Windows terminal):" >&2
    echo "       it installs local-subs on Windows itself, where it can use any GPU." >&2
    exit 1
fi
exec ./linux/setup.sh "$@"
