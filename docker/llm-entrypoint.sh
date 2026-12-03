#!/bin/sh
# Starts llama-server on the best available GPU, or refuses to start. There is no CPU mode.
set -eu

MODEL_HF_REPO="${MODEL_HF_REPO:-tencent/Hy-MT2-7B-GGUF}"
MODEL_HF_FILE="${MODEL_HF_FILE:-Hy-MT2-7B-Q4_K_M.gguf}"
LLM_PARALLEL="${LLM_PARALLEL:-4}"
CTX_SIZE="${CTX_SIZE:-8192}"
MIN_VRAM_MIB="${MIN_VRAM_MIB:-6000}"

log() { echo "[llm] $*"; }

# Lines look like: "  Vulkan0: AMD Radeon RX 6700 XT (RADV NAVI22) (12272 MiB, 11800 MiB free)"
#              or: "  CUDA0: NVIDIA GeForce RTX 3060 (12288 MiB, 11900 MiB free)"
devices="$(/app/llama-server --list-devices 2>/dev/null | grep -E '^[[:space:]]+[A-Za-z]+[0-9]+:' || true)"
# Software renderers are not GPUs.
gpus="$(printf '%s\n' "$devices" | grep -viE 'llvmpipe|lavapipe|softpipe|swiftshader' | grep -v '^$' || true)"

if [ -z "$gpus" ]; then
    cat >&2 <<'MSG'
================================================================================
 ERROR: no supported GPU found. This translator runs on a GPU only.

 llama.cpp could not see a usable GPU inside the container. Check:
   1. You installed with ./install.sh (it picks the setup for your GPU).
   2. The host GPU driver works:
        AMD / Intel:  ls -l /dev/dri   (amdgpu / i915 / xe driver + Mesa)
        NVIDIA:       nvidia-smi       (plus the NVIDIA Container Toolkit)
   3. If running inside a VM/LXC, the GPU is passed through to it.
================================================================================
MSG
    if [ -n "$devices" ]; then
        echo "Devices seen (software only):" >&2
        printf '%s\n' "$devices" >&2
    fi
    exit 1
fi

# Pick one GPU: prefer dedicated cards over Intel integrated graphics, then the most memory.
best="$(printf '%s\n' "$gpus" | awk '
    {
        line = $0; sub(/^[[:space:]]+/, "", line)
        id = line; sub(/:.*/, "", id)
        total = 0
        if (match(line, /\(([0-9]+) MiB, [0-9]+ MiB free\)/)) {
            m = substr(line, RSTART + 1); sub(/ MiB.*/, "", m); total = m + 0
        }
        dedicated = (line ~ /Intel/) ? 0 : 1
        score = dedicated * 10000000 + total
        if (score > best_score) { best_score = score; best = id "\t" total "\t" line }
    }
    END { print best }')"
device_id="$(printf '%s' "$best" | cut -f1)"
total_mib="$(printf '%s' "$best" | cut -f2)"
log "Using GPU: $(printf '%s' "$best" | cut -f3)"
if [ "$(printf '%s\n' "$gpus" | wc -l)" -gt 1 ]; then
    log "Other GPUs found and left unused:"
    printf '%s\n' "$gpus" | grep -v "^[[:space:]]*${device_id}:" | sed 's/^[[:space:]]*/[llm]   /'
fi

if [ "${total_mib:-0}" -gt 0 ] && [ "$total_mib" -lt "$MIN_VRAM_MIB" ]; then
    log "WARNING: GPU has ${total_mib} MiB of memory; ${MODEL_HF_FILE} needs about ${MIN_VRAM_MIB} MiB."
    log "WARNING: loading may fail or be slow. Consider a smaller model/quant in .env."
fi

log "Model: ${MODEL_HF_REPO}/${MODEL_HF_FILE} (downloaded on first start, cached in the 'models' volume)"
log "Slots: ${LLM_PARALLEL} parallel, context ${CTX_SIZE}"

exec /app/llama-server \
    --hf-repo "$MODEL_HF_REPO" \
    --hf-file "$MODEL_HF_FILE" \
    --device "$device_id" \
    --n-gpu-layers 999 \
    --parallel "$LLM_PARALLEL" \
    --ctx-size "$CTX_SIZE" \
    --jinja \
    "$@"
