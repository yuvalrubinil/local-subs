# local-subs: local translation API

A small HTTP API that translates text with **Hy-MT2 7B (Q4_K_M)** running locally on your GPU via llama.cpp. It is meant for a home server and is called by devices on the same network. A Stremio addon that uses it is planned next.

## Requirements

- Linux with Docker and Docker Compose v2
- **A supported GPU.** There is no CPU mode.
  - **NVIDIA:** the NVIDIA driver (`nvidia-smi` works) plus the [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
  - **AMD:** the `amdgpu` driver plus Mesa (installed by default on most distros)
  - **Intel Arc / iGPU:** Mesa
  - About 6 GB of GPU memory for the 7B Q4 model
- About 5 GB of disk space for the model

## Install (one command)

```bash
git clone <this repo> local-subs && cd local-subs
./install.sh
```

`install.sh` detects the hardware and sets the installation up for it:

| Detected | llama.cpp build |
|---|---|
| NVIDIA GPU, with a working driver and the container toolkit | CUDA (`server-cuda`) |
| AMD or Intel GPU | Vulkan (`server-vulkan`) |
| NVIDIA present but its driver or toolkit missing | warns and explains the fix, then uses an AMD/Intel GPU if one exists |
| No supported GPU | stops with an error |

- **Settings by GPU memory:** the number of parallel translations and the context size are set from the GPU's memory:
  - under 6 GB: 2 at once, context 4096
  - 6–10 GB: 4 at once, context 8192
  - 10 GB or more: 8 at once, context 16384
- **Several GPUs:** the model server uses one GPU only, preferring a dedicated card over Intel integrated graphics, then the one with the most memory.
- **Saved choices:** the choices go into a marked block in `.env`, so plain `docker compose` commands keep working afterwards.
- **First start:** the model is downloaded once into the `models` Docker volume (about 4.6 GB). The script shows the progress and prints the API's address when it's ready.

Other options:

```bash
./install.sh --dry-run          # only show what it would choose
./install.sh --backend vulkan   # force a backend (cuda | vulkan)
```

After a hardware or driver change, run `./install.sh` again.

Other commands:
- **Logs:** `docker compose logs -f llm`
- **Update:** `git pull && ./install.sh`
- **Uninstall:** `docker compose down -v --rmi all` (also deletes the model)

## Usage

```bash
curl -X POST http://<server-ip>:8080/translate \
  -H 'Content-Type: application/json' \
  -d '{"texts": ["Hello, how are you?", "See you tomorrow."], "target_lang": "he"}'
```

```json
{"translations": ["שלום, מה שלומך?", "נתראה מחר."], "target_lang": "he", "source_lang": null, "model": "Hy-MT2-7B-Q4_K_M"}
```

| Endpoint | Description |
|---|---|
| `POST /translate` | Body: `texts` (list) **or** `text` (string), `target_lang`, and optionally `source_lang`. Translations come back in the same order. |
| `GET /health` | `200` when the model is ready, `503` while it is loading |
| `GET /languages` | The 38 supported language codes |
| `GET /docs` | Interactive API docs |

- **Language codes:** use ISO 639-1 codes (`he`, `en`, `zh-Hant`, ...). ISO 639-2 codes that Stremio uses (`heb`, `eng`, ...) are also accepted.
- **Repeated text:** repeated segments are translated once and kept in an in-memory cache.
- **Blank segments:** returned as they are.

To find the server's LAN IP, run `hostname -I | awk '{print $1}'` on the server.

## Configuration

Edit `.env`, which `install.sh` creates, then run `docker compose up -d`. The main settings:

| Variable | Default | Meaning |
|---|---|---|
| `API_PORT` | `8080` | Port on the host |
| `API_KEY` | *(empty)* | If set, every request must send an `X-API-Key` header. Use it when the API is exposed beyond your LAN. |
| `MODEL_HF_REPO` / `MODEL_HF_FILE` | `tencent/Hy-MT2-7B-GGUF` / `Hy-MT2-7B-Q4_K_M.gguf` | The model to download |
| `LLM_PARALLEL` | set by `install.sh` | Segments translated at the same time |
| `CTX_SIZE` | set by `install.sh` | Total context, shared between the parallel slots |

## Troubleshooting

- **"NVIDIA driver is not working":** `nvidia-smi` must work on the host. Install or load the NVIDIA driver, then run `./install.sh` again.
- **"NVIDIA Container Toolkit is missing":** install the toolkit, run `sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker`, then run `./install.sh` again.
- **AMD/Intel but no `/dev/dri` render device:** the GPU driver isn't loaded. Check with `lsmod | grep -E 'amdgpu|i915|xe'`.
- **Proxmox / VM / LXC:** the GPU must be passed through to the machine that runs Docker.
- **Model server log says `ERROR: no supported GPU found`:** the container can't see the GPU. Run `./install.sh` again and read its warnings.

## Development

```bash
python3 -m venv .venv && .venv/bin/pip install -e '.[dev]'
.venv/bin/pytest
```

The API tests replace `llama-server` with a fake, so they don't need a GPU or the model.
