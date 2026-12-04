# local-subs: local translation API

A small HTTP API that translates text with **Hy-MT2 7B (Q4_K_M)** running locally on your GPU via llama.cpp. It is meant for a home server and is called by devices on the same network. It comes with a **Stremio addon** that translates subtitles into your language while you watch.

**New here? Follow the step-by-step [install guide](INSTALL.md).** This README is the reference.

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
git clone https://github.com/yuvalrubinil/local_subs.git local-subs && cd local-subs
./setup.sh
```

`setup.sh` asks which setup you want: one computer, a home server, or a home server used from anywhere through a VPN. It installs what's missing for that setup (Docker, the NVIDIA driver and container toolkit, the Stremio app), then runs `install.sh`. It doesn't install a VPN: connect the server to the VPN you use, and it finds it. If Docker and the GPU driver are already set up, you can run `./install.sh` directly.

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
- **First start:** the model is downloaded once into the `models` Docker volume (about 4.6 GB). The script shows the progress and prints the API's address and the Stremio addon's install link when it's ready.

Other options:

```bash
./install.sh --dry-run          # only show what it would choose
./install.sh --backend vulkan   # force a backend (cuda | vulkan)
```

After a hardware or driver change, run `./install.sh` again.

Other commands:
- **Logs:** `docker compose logs -f llm`
- **Update:** `git pull && ./install.sh`
- **Uninstall:** `docker compose down -v --rmi all` (also deletes the model and the saved translations)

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
| `POST /translate` | Body: `texts` (list) **or** `text` (string), `target_lang`, and optionally `source_lang` and `context`. Translations come back in the same order. |
| `GET /health` | `200` when the model is ready, `503` while it is loading |
| `GET /languages` | The 38 supported language codes |
| `GET /docs` | Interactive API docs |

- **Language codes:** use ISO 639-1 codes (`he`, `en`, `zh-Hant`, ...). ISO 639-2 codes that Stremio uses (`heb`, `eng`, ...) are also accepted.
- **Context:** with `"context": true`, the texts are treated as consecutive lines of one document, such as subtitles. They are translated in groups of 8, so each line is translated with its neighbours in view: who is speaking, gender, what "it" refers to. If the model doesn't return one translation per line, the group is split and tried again; a line on its own is translated with the lines around it given as background. The Stremio addon always uses this.
- **Repeated text:** without `context`, repeated segments are translated once. Results are kept in an in-memory cache.
- **Blank segments:** returned as they are.

To find the server's LAN IP, run `hostname -I | awk '{print $1}'` on the server.

## Stremio addon

The addon adds a translated subtitle to every movie and episode in Stremio. It takes the best English subtitle from OpenSubtitles (one that matches your video file when there is one) and translates it with the model on your server, 8 lines at a time so each line is translated with its neighbours as context.

### Install it

1. On the device where you use Stremio, open one of the links that `install.sh` printed at the end:
   - on the server itself: `https://127-0-0-1.local-ip.sh:7000/configure`
   - on other devices at home: `https://<server-ip-with-dashes>.local-ip.sh:7000/configure`, for example `https://192-168-1-10.local-ip.sh:7000/configure` for a server at `192.168.1.10`
2. Choose your language and press **Install in Stremio** (Stremio app). In Stremio Web, or on a TV, copy the address shown below the button and paste it into the search box on Stremio's **Addons** page.
3. Install it once per Stremio account: Stremio syncs addons to all your devices, including TVs and phones.

The configure page also has a **Translation API address** field. Leave it empty when the addon runs on the same computer as the API, which is what `install.sh` sets up. To have the addon use the API on another computer, enter its address, for example `http://192.168.1.10:8080`, and press **Test connection**. The addon sends the translations there, so the address must be reachable from the addon's server, not from your device. If that API has an `API_KEY`, open **API key** and enter it. The address and key are saved in the addon's install link.

### Away from home, through a VPN

Any VPN that gives the server an address your devices can reach works: [Tailscale](https://tailscale.com), ZeroTier, WireGuard, NetBird, Headscale, and others. `install.sh` prints a link for every network the server is on, VPNs included. With Tailscale, for example, the link is `https://100-64-0-5.local-ip.sh:7000/configure`.

Install the addon from the VPN link, and it works wherever you are, as long as the device is connected to the VPN. The addon and the API stay on the server; only Stremio reaches them through the VPN.

To find the server's address on the VPN, run `ip -4 -brief addr` on the server (with Tailscale: `tailscale ip -4`).

### Watching

- Start a movie or an episode, open the subtitles menu and pick the track in your language. It is labelled with the language; the subtitles from other addons appear next to it.
- **The first time takes a few minutes.** Translation starts as soon as the video starts, from the beginning of the movie. When you pick the track before it is done, the lines translated so far are in your language and the rest are still in English; the first English line says how far along it is. Pick the track again a little later to load the full translation.
- Finished translations are saved in the `subs` Docker volume, so the next time it loads at once.

### Why the `local-ip.sh` address

Stremio installs addons only over HTTPS, except at `127.0.0.1`. A plain `http://192.168.x.x` address is refused. [local-ip.sh](https://local-ip.sh) is a free public service: the name `192-168-1-10.local-ip.sh` points to `192.168.1.10`, and it publishes a valid HTTPS certificate for these names. The addon downloads that certificate when it starts and checks for a renewed one twice a day.

- Your devices need internet access to look up the name; the subtitles themselves go only between your devices and your server.
- The certificate's key is public, so the connection is not private from others on the same network. That's fine at home; don't expose the addon to the internet this way.
- The addon connects to whatever API address is entered on its configure page. Keep it on your home network or tailnet, not open to the internet.
- If you only use Stremio on the server itself, you can set `ADDON_TLS=off` and install `http://127.0.0.1:7000/he/manifest.json` instead.

## Configuration

Edit `.env`, which `install.sh` creates, then run `docker compose up -d`. The main settings:

| Variable | Default | Meaning |
|---|---|---|
| `API_PORT` | `8080` | Port on the host |
| `API_KEY` | *(empty)* | If set, every request must send an `X-API-Key` header. Use it when the API is exposed beyond your LAN. |
| `MODEL_HF_REPO` / `MODEL_HF_FILE` | `tencent/Hy-MT2-7B-GGUF` / `Hy-MT2-7B-Q4_K_M.gguf` | The model to download |
| `LLM_PARALLEL` | set by `install.sh` | Segments translated at the same time |
| `CTX_SIZE` | set by `install.sh` | Total context, shared between the parallel slots |
| `ADDON_PORT` | `7000` | Port of the Stremio addon on the host |
| `ADDON_SOURCE_LANGS` | `eng` | Subtitle languages to translate from, in order of preference (ISO 639-2, comma separated), e.g. `eng,spa` |
| `ADDON_TLS` | `local-ip` | `local-ip` for HTTPS on the network; `off` for plain HTTP (Stremio on the server only) |
| `ADDON_MAX_JOBS` | `2` | Subtitle files translated at the same time |

## Troubleshooting

- **"NVIDIA driver is not working":** `nvidia-smi` must work on the host. Install or load the NVIDIA driver, then run `./install.sh` again.
- **"NVIDIA Container Toolkit is missing":** install the toolkit, run `sudo nvidia-ctk runtime configure --runtime=docker && sudo systemctl restart docker`, then run `./install.sh` again.
- **AMD/Intel but no `/dev/dri` render device:** the GPU driver isn't loaded. Check with `lsmod | grep -E 'amdgpu|i915|xe'`.
- **Proxmox / VM / LXC:** the GPU must be passed through to the machine that runs Docker.
- **Model server log says `ERROR: no supported GPU found`:** the container can't see the GPU. Run `./install.sh` again and read its warnings.
- **The addon's `local-ip.sh` page doesn't open:** some routers block DNS names that point to home addresses ("DNS rebinding protection"). Check with `nslookup 192-168-1-10.local-ip.sh` on the device. If it fails, allow `local-ip.sh` in the router's DNS rebinding settings (Fritz!Box, OpenWrt, pfSense and Pi-hole have one), or set the device's DNS to a public server.
- **No translated subtitle in Stremio:** OpenSubtitles has no subtitle in a source language for that video. Add more languages to `ADDON_SOURCE_LANGS`. The addon's log shows what it is doing: `docker compose logs -f addon`.

## Development

```bash
python3 -m venv .venv && .venv/bin/pip install -e '.[dev]'
.venv/bin/pytest
```

The API tests replace `llama-server` with a fake, so they don't need a GPU or the model. The addon tests replace OpenSubtitles and the API with fakes.

To run the addon outside Docker, against an API on this machine:

```bash
ADDON_API_URL=http://localhost:8080 ADDON_DATA_DIR=./addon-data .venv/bin/python -m addon
```
