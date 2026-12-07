#!/usr/bin/env bash
# Removes local-subs from this computer: its containers, the translation model, the
# saved subtitles, its Docker images, and this folder with the code and the settings.
# Then it can remove the programs the installer may have added (Docker, the NVIDIA
# Container Toolkit, the Stremio app). It asks about each one; the default is to keep it.
#
#   ./uninstall.sh                ask, then remove local-subs
#   ./uninstall.sh --purge        also remove those programs, without asking about each
#   ./uninstall.sh --yes          don't ask; keep those programs
#   ./uninstall.sh --dry-run      only show what it would do
#
# ./uninstall.sh in the folder above starts this script. It works from that folder.
set -euo pipefail
cd "$(dirname "$0")/.."

PURGE=0; YES=0; DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --purge) PURGE=1 ;;
        --yes|-y) YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Runs a command, or only prints it in a dry run.
run() {
    if [ "$DRY_RUN" = 1 ]; then printf '    would run: %s\n' "$*"; else "$@"; fi
}

# ask "Question?" Y|N  -> returns 0 for yes
ask() {
    local default="$2" answer
    if [ "$YES" = 1 ] || ! { : < /dev/tty; } 2>/dev/null; then [ "$default" = Y ]; return; fi
    local hint="[Y/n]"; [ "$default" = N ] && hint="[y/N]"
    read -r -p "$1 $hint " answer < /dev/tty || answer=""
    answer="${answer:-$default}"
    [[ "$answer" =~ ^[Yy] ]]
}
# A program the installer may have added: yes with --purge, otherwise ask (default: keep).
ask_extra() { [ "$PURGE" = 1 ] || ask "$1" N; }

SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO="sudo"
USER="${USER:-$(id -un)}"
has_apt=0; command -v apt-get >/dev/null && has_apt=1

# apt_purge pkg...: removes the ones that are installed (apt stops at a name it doesn't know).
apt_purge() {
    local pkg installed=()
    for pkg in "$@"; do
        dpkg -s "$pkg" >/dev/null 2>&1 && installed+=("$pkg")
    done
    [ "${#installed[@]}" -eq 0 ] || run $SUDO apt-get purge -y "${installed[@]}"
}

# This folder is deleted at the end: make sure it is the local-subs folder.
ROOT="$(pwd -P)"
{ [ -f pyproject.toml ] && grep -q '^name = "local-subs"' pyproject.toml && [ -f docker-compose.yml ]; } \
    || die "$ROOT is not the local-subs folder; nothing was removed."
{ [ "$ROOT" != / ] && [ "$ROOT" != "$(cd "$HOME" && pwd -P)" ]; } || die "Refusing to delete $ROOT."

[ "$DRY_RUN" = 1 ] && info "Dry run: nothing will be changed."

# ------------------------------------------------------------------ 1. what to remove
has_docker=0; command -v docker >/dev/null && has_docker=1
has_toolkit=0; dpkg -s nvidia-container-toolkit >/dev/null 2>&1 && has_toolkit=1
has_stremio=0
command -v flatpak >/dev/null && flatpak info com.stremio.Stremio >/dev/null 2>&1 && has_stremio=1

echo "This removes local-subs from this computer:"
echo "  - its containers, the translation model and the saved subtitles"
echo "  - its Docker images"
echo "  - this folder, with the code and the settings: $ROOT"
[ "$DRY_RUN" = 1 ] || ask "Remove local-subs?" Y || { echo "Nothing was removed."; exit 0; }

rm_cache=0; rm_stremio=0; rm_toolkit=0; rm_docker=0
if [ "$has_docker" = 1 ] || [ "$has_toolkit" = 1 ] || [ "$has_stremio" = 1 ]; then
    [ "$PURGE" = 1 ] || [ "$YES" = 1 ] || { echo; echo "The installer may also have added the programs below. Keep the ones you use for other things."; }
    if [ "$has_stremio" = 1 ] && ask_extra "Remove the Stremio app and its data?"; then rm_stremio=1; fi
    if [ "$has_apt" = 1 ]; then
        if [ "$has_toolkit" = 1 ] && ask_extra "Remove the NVIDIA Container Toolkit?"; then rm_toolkit=1; fi
        if [ "$has_docker" = 1 ] && ask_extra "Remove Docker? This deletes ALL Docker containers, images and volumes on this computer, not only those of local-subs."; then rm_docker=1; fi
    fi
    if [ "$has_docker" = 1 ] && [ "$rm_docker" = 0 ] && ask_extra "Clear Docker's build cache? Other Docker projects use it too; they rebuild it when needed."; then rm_cache=1; fi
fi

# ------------------------------------------------------------------ 2. local-subs in Docker
if [ "$has_docker" = 1 ]; then
    DOCKER="docker"
    docker info >/dev/null 2>&1 || DOCKER="$SUDO docker"
    if $DOCKER info >/dev/null 2>&1; then
        info "Removing the containers, the model, the saved subtitles and the images"
        # -f: the base file alone names every container, volume and image, whatever .env says.
        run $DOCKER compose -f docker-compose.yml down -v --rmi all --remove-orphans
        for image in ghcr.io/ggml-org/llama.cpp:server-cuda ghcr.io/ggml-org/llama.cpp:server-vulkan python:3.12-slim; do
            $DOCKER image inspect "$image" >/dev/null 2>&1 || continue
            if [ "$DRY_RUN" = 1 ]; then
                run $DOCKER image rm "$image"
            elif $DOCKER image rm "$image" >/dev/null 2>&1; then
                ok "Removed image $image"
            else
                # A container of another project uses it.
                warn "Kept image $image: something else uses it."
            fi
        done
        if [ "$rm_cache" = 1 ]; then
            info "Clearing Docker's build cache"
            run $DOCKER builder prune -af >/dev/null
        fi
    elif [ "$rm_docker" = 1 ]; then
        warn "Docker is not running; its data is deleted with Docker below."
    else
        die "Docker is not running, so the model and the saved subtitles can't be removed. Start it (sudo systemctl start docker) and run ./uninstall.sh again. Nothing was removed."
    fi
else
    ok "Docker is not installed: no containers, model or images to remove"
fi

# ------------------------------------------------------------------ 3. programs
if [ "$rm_stremio" = 1 ]; then
    info "Removing the Stremio app"
    run $SUDO flatpak uninstall -y --noninteractive --delete-data com.stremio.Stremio
fi

if [ "$rm_toolkit" = 1 ]; then
    info "Removing the NVIDIA Container Toolkit"
    apt_purge nvidia-container-toolkit nvidia-container-toolkit-base libnvidia-container-tools libnvidia-container1
    run $SUDO rm -f /etc/apt/sources.list.d/nvidia-container-toolkit.list /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
    # Docker stays: take the "nvidia" runtime, which is gone now, out of its settings.
    if [ "$rm_docker" = 0 ] && [ -f /etc/docker/daemon.json ] && grep -q nvidia /etc/docker/daemon.json; then
        if command -v python3 >/dev/null; then
            run $SUDO python3 -c '
import json, sys
path = "/etc/docker/daemon.json"
data = json.load(open(path))
data.get("runtimes", {}).pop("nvidia", None)
if not data.get("runtimes"): data.pop("runtimes", None)
if data.get("default-runtime") == "nvidia": data.pop("default-runtime")
json.dump(data, open(path, "w"), indent=4)
'
            run $SUDO systemctl restart docker
        else
            warn "Delete the \"nvidia\" entry under \"runtimes\" in /etc/docker/daemon.json, then run: sudo systemctl restart docker"
        fi
    fi
fi

if [ "$rm_docker" = 1 ]; then
    info "Removing Docker and all its data"
    command -v systemctl >/dev/null && run $SUDO systemctl stop docker.socket docker containerd || true
    apt_purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
        docker-ce-rootless-extras docker-model-plugin docker.io docker-compose-v2
    run $SUDO rm -rf /var/lib/docker /var/lib/containerd /etc/docker
    run $SUDO sh -c 'rm -f /etc/apt/sources.list.d/docker.* /etc/apt/keyrings/docker.*'
    getent group docker >/dev/null && run $SUDO groupdel docker || true
fi
if [ "$rm_toolkit" = 1 ] || [ "$rm_docker" = 1 ]; then
    run $SUDO apt-get autoremove -y
fi

# ------------------------------------------------------------------ 4. this folder
info "Deleting $ROOT"
cd /
run rm -rf -- "$ROOT" || warn "Some files could not be deleted. Run: sudo rm -rf '$ROOT'"

echo
if [ "$DRY_RUN" = 1 ]; then echo "Dry run: nothing was removed. Without --dry-run:"; else echo "local-subs is removed."; fi
echo "  One step is left, in Stremio: open Addons, find \"Local Subs\" and press Uninstall."
echo "  Do it once, on any device signed in to your account."
kept=""
[ "$has_docker" = 1 ] && [ "$rm_docker" = 0 ] && kept+="Docker, "
[ "$has_toolkit" = 1 ] && [ "$rm_toolkit" = 0 ] && kept+="the NVIDIA Container Toolkit, "
[ "$has_stremio" = 1 ] && [ "$rm_stremio" = 0 ] && kept+="the Stremio app, "
[ -n "$kept" ] && echo "  Kept: ${kept%, }. To remove them too: see \"Uninstall\" in the README."
echo "  The NVIDIA driver, git, curl and flatpak are never removed: other programs use them."
exit 0
