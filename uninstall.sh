#!/usr/bin/env bash
# Removes local-subs from this computer. It starts the uninstaller for this system:
# linux/uninstall.sh on Linux, windows/uninstall.ps1 on Windows (Git Bash, MSYS2, Cygwin).
#
#   ./uninstall.sh                ask, then remove local-subs
#   ./uninstall.sh --purge        also remove the programs the installer may have added
#   ./uninstall.sh --yes          don't ask; keep those programs
#   ./uninstall.sh --dry-run      only show what it would do
set -euo pipefail
cd "$(dirname "$0")"

case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        args=()
        while [ $# -gt 0 ]; do
            case "$1" in
                --purge) args+=(-Purge) ;;
                --yes|-y) args+=(-Yes) ;;
                --dry-run) args+=(-DryRun) ;;
                *) args+=("$1") ;;
            esac
            shift
        done
        exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$PWD/windows/uninstall.ps1")" "${args[@]}" ;;
esac
if grep -qi microsoft /proc/version 2>/dev/null; then
    echo "ERROR: this is WSL. Run uninstall.cmd from Windows instead (in a Windows terminal)." >&2
    exit 1
fi
exec ./linux/uninstall.sh "$@"
