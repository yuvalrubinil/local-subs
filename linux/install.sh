#!/usr/bin/env bash
# One-command installer: detects the GPU, picks the matching llama.cpp build and
# settings, writes them to .env, then starts the model server, the API and the
# Stremio addon with Docker Compose.
#
#   ./linux/install.sh                  detect and install
#   ./linux/install.sh --dry-run        only show what would be chosen
#   ./linux/install.sh --backend cuda   force a backend (cuda | vulkan)
#
# It works from the folder above this one, where .env and docker-compose.yml are.
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN=0
FORCE_BACKEND=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --backend) FORCE_BACKEND="${2:-}"; shift ;;
        -h|--help) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
case "$FORCE_BACKEND" in ""|cuda|vulkan) ;; *) echo "--backend must be cuda or vulkan" >&2; exit 2 ;; esac

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- prerequisites
command -v docker >/dev/null || die "Docker is not installed. See https://docs.docker.com/engine/install/"
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is missing (the 'docker compose' command)."
docker info >/dev/null 2>&1 || die "Cannot talk to Docker. Is it running, and is your user in the 'docker' group?"

# ---------------------------------------------------------------- detect GPUs
# PCI display controllers (class 0x03xxxx) by vendor.
has_nvidia=0; has_amd=0; has_intel=0
for dev in /sys/bus/pci/devices/*; do
    [ -r "$dev/class" ] || continue
    case "$(cat "$dev/class")" in 0x03*) ;; *) continue ;; esac
    case "$(cat "$dev/vendor")" in
        0x10de) has_nvidia=1 ;;
        0x1002) has_amd=1 ;;
        0x8086) has_intel=1 ;;
    esac
done

nvidia_driver_ok=0; nvidia_runtime_ok=0; nvidia_vram=0; nvidia_name=""
if [ "$has_nvidia" = 1 ] && command -v nvidia-smi >/dev/null && nvidia-smi >/dev/null 2>&1; then
    nvidia_driver_ok=1
    # Largest card.
    read -r nvidia_vram nvidia_name < <(nvidia-smi --query-gpu=memory.total,name --format=csv,noheader,nounits \
        | sed 's/, /\t/' | sort -t$'\t' -k1,1nr | head -n1 | tr '\t' ' ')
    if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"' \
        || ls /etc/cdi/nvidia*.yaml /var/run/cdi/nvidia*.yaml >/dev/null 2>&1; then
        nvidia_runtime_ok=1
    fi
fi

dri_ok=0
ls /dev/dri/renderD* >/dev/null 2>&1 && dri_ok=1

# Dedicated AMD memory from the amdgpu driver (largest card).
amd_vram=0
for f in /sys/class/drm/card*/device/mem_info_vram_total; do
    [ -r "$f" ] || continue
    mib=$(( $(cat "$f") / 1024 / 1024 ))
    [ "$mib" -gt "$amd_vram" ] && amd_vram=$mib
done

info "Detected GPUs: $( [ $has_nvidia = 1 ] && printf 'NVIDIA ' )$( [ $has_amd = 1 ] && printf 'AMD ' )$( [ $has_intel = 1 ] && printf 'Intel' )"

# ---------------------------------------------------------------- choose backend
backend=""; vram=0; gpu_desc=""
vulkan_possible() { [ "$dri_ok" = 1 ] && { [ "$has_amd" = 1 ] || [ "$has_intel" = 1 ]; }; }
use_vulkan() {
    backend=vulkan
    if [ "$has_amd" = 1 ]; then
        gpu_desc="AMD (Vulkan)"; vram=$amd_vram
    else
        # Intel integrated graphics share system RAM; assume about half is usable.
        gpu_desc="Intel (Vulkan)"
        vram=$(( $(awk '/MemTotal/ {print $2}' /proc/meminfo) / 1024 / 2 ))
    fi
}

if [ -n "$FORCE_BACKEND" ]; then
    info "Backend forced: $FORCE_BACKEND"
    if [ "$FORCE_BACKEND" = cuda ]; then
        [ "$nvidia_driver_ok" = 1 ] || die "CUDA needs a working NVIDIA driver (nvidia-smi failed)."
        [ "$nvidia_runtime_ok" = 1 ] || die "CUDA needs the NVIDIA Container Toolkit: https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html"
        backend=cuda; vram=$nvidia_vram; gpu_desc="NVIDIA $nvidia_name (CUDA)"
    else
        vulkan_possible || die "Vulkan needs an AMD or Intel GPU with a render device in /dev/dri."
        use_vulkan
    fi
elif [ "$has_nvidia" = 1 ] && [ "$nvidia_driver_ok" = 1 ] && [ "$nvidia_runtime_ok" = 1 ]; then
    backend=cuda; vram=$nvidia_vram; gpu_desc="NVIDIA $nvidia_name (CUDA)"
else
    if [ "$has_nvidia" = 1 ]; then
        if [ "$nvidia_driver_ok" = 0 ]; then
            warn "An NVIDIA GPU is present but its driver is not working (nvidia-smi failed)."
            warn "Install/load the NVIDIA driver to use it: https://www.nvidia.com/drivers"
        else
            warn "NVIDIA driver works, but Docker cannot use the GPU: the NVIDIA Container Toolkit is missing."
            warn "Install it: https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html"
        fi
    fi
    if vulkan_possible; then
        use_vulkan
        [ "$has_nvidia" = 1 ] && warn "Falling back to the $gpu_desc GPU. Re-run ./linux/install.sh after fixing NVIDIA to use it."
    elif [ "$has_amd" = 1 ] || [ "$has_intel" = 1 ]; then
        die "An AMD/Intel GPU is present but /dev/dri has no render device. Check that the amdgpu/i915 driver is loaded (lsmod | grep -E 'amdgpu|i915|xe'), or that the GPU is passed through to this VM/LXC."
    else
        die "No supported GPU found. This translator needs an NVIDIA, AMD or Intel GPU (there is no CPU mode)."
    fi
fi

# ---------------------------------------------------------------- tune for memory
# The 7B Q4 model takes ~4.6 GB; the rest goes to context for parallel slots.
if [ "$vram" -le 0 ]; then
    parallel=4; ctx=8192; warn "Could not read GPU memory size; using default settings."
elif [ "$vram" -lt 6144 ]; then
    parallel=2; ctx=4096; warn "GPU has only ${vram} MiB of memory; the 7B model needs about 6 GB and may not fit."
elif [ "$vram" -lt 10240 ]; then
    parallel=4; ctx=8192
else
    parallel=8; ctx=16384
fi

case "$backend" in
    cuda)   llama_image=ghcr.io/ggml-org/llama.cpp:server-cuda ;;
    vulkan) llama_image=ghcr.io/ggml-org/llama.cpp:server-vulkan ;;
esac

info "GPU:     $gpu_desc, ${vram} MiB"
info "Build:   $llama_image"
info "Tuning:  $parallel parallel translations, context $ctx"

# ---------------------------------------------------------------- write .env
# Settings this script owns live in a marked block; keys the user set
# elsewhere in .env are left alone and not written to the block.
BEGIN="# >>> set by install.sh (re-run it to update) >>>"
END="# <<< set by install.sh <<<"
env_src=.env; [ -f .env ] || env_src=.env.example
# An earlier .env.example began with "l#", which Docker Compose rejects; repair a .env copied from it.
user_env="$(awk -v b="$BEGIN" -v e="$END" '$0==b{skip=1;next} $0==e{skip=0;next} skip{next} NR==1{sub(/^l# /,"# ")} {print}' "$env_src")"
user_has() { printf '%s\n' "$user_env" | grep -qE "^[[:space:]]*$1="; }

block="$BEGIN"$'\n'
block+="GPU_BACKEND=$backend"$'\n'
block+="COMPOSE_FILE=docker-compose.yml:linux/docker-compose.$backend.yml"$'\n'
block+="LLAMA_IMAGE=$llama_image"$'\n'
user_has LLM_PARALLEL || block+="LLM_PARALLEL=$parallel"$'\n'
user_has CTX_SIZE     || block+="CTX_SIZE=$ctx"$'\n'
block+="$END"

if [ "$DRY_RUN" = 1 ]; then
    info "Dry run: would write to .env:"
    printf '%s\n' "$block"
    exit 0
fi

printf '%s\n%s\n' "$user_env" "$block" > .env
info "Saved settings to .env"

# ---------------------------------------------------------------- start
info "Building and starting the model server (first start downloads ~4.6 GB)..."
docker compose up -d --build llm

cid="$(docker compose ps -q llm)"
docker compose logs -f --since 0s llm &
logs_pid=$!
trap 'kill $logs_pid 2>/dev/null || true' EXIT
while :; do
    state="$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}} {{.RestartCount}}' "$cid")"
    case "$state" in
        "running healthy "*) break ;;
        *unhealthy*|exited*|dead*) kill $logs_pid 2>/dev/null || true; die "The model server failed to start (see the log above)." ;;
    esac
    [ "${state##* }" -gt 0 ] && { kill $logs_pid 2>/dev/null || true; die "The model server keeps restarting (see the log above)."; }
    sleep 5
done
kill $logs_pid 2>/dev/null || true

info "Model loaded. Starting the API and the Stremio addon..."
docker compose up -d --build api addon

env_value() { { grep -E "^$1=" .env || true; } | tail -n1 | cut -d= -f2; }
port="$(env_value API_PORT)"; port="${port:-8080}"
addon_port="$(env_value ADDON_PORT)"; addon_port="${addon_port:-7000}"
ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
info "Done. The translation API is at http://${ip:-localhost}:${port}"
echo "    Try: curl -X POST http://${ip:-localhost}:${port}/translate -H 'Content-Type: application/json' \\"
echo "              -d '{\"text\": \"Hello, how are you?\", \"target_lang\": \"he\"}'"
echo
info "Stremio addon: open the link that fits where Stremio runs, to install it:"
if [ "$(env_value ADDON_TLS)" = off ]; then
    echo "    On this computer:                     http://127.0.0.1:${addon_port}/configure"
else
    printf '    %-38s https://127-0-0-1.local-ip.sh:%s/configure\n' "On this computer:" "$addon_port"
    # One link per network this computer is on; VPNs (Tailscale, ZeroTier, WireGuard, ...) work from anywhere.
    networks="$(ip -4 -o addr show scope global 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $2, $4}' || true)"
    [ -n "$networks" ] || networks="lan ${ip}"
    while read -r ifname addr; do
        [ -n "$addr" ] || continue
        case "$ifname" in
            docker*|br-*|veth*|virbr*|lxc*|cni*|flannel*|cali*|podman*) continue ;;
            tailscale*) label="Anywhere, over Tailscale:" ;;
            zt*)        label="Anywhere, over ZeroTier:" ;;
            wt*)        label="Anywhere, over NetBird:" ;;
            wg*)        label="Anywhere, over WireGuard ($ifname):" ;;
            nebula*)    label="Anywhere, over Nebula:" ;;
            tun*|tap*)  label="Over the VPN on $ifname:" ;;
            *)          label="On other devices at home ($ifname):" ;;
        esac
        printf '    %-38s https://%s.local-ip.sh:%s/configure\n' "$label" "${addr//./-}" "$addon_port"
    done <<< "$networks"
fi
