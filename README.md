<p align="center">
  <img src="docs/logo.svg" alt="local-subs logo" width="140" height="140">
</p>

<h1 align="center">local-subs</h1>

<p align="center">
  <b>Subtitles in your language, generated on your own GPU.</b><br>
  A self-hosted Stremio addon that translates subtitles with a local AI translation model.
</p>

<p align="center">
  <img alt="Stremio addon" src="https://img.shields.io/badge/Stremio-addon-0f2f3a?style=flat-square">
  <img alt="Runs locally" src="https://img.shields.io/badge/runs-100%25%20locally-14b8a6?style=flat-square">
  <img alt="GPU: NVIDIA, AMD, Intel" src="https://img.shields.io/badge/GPU-NVIDIA%20%7C%20AMD%20%7C%20Intel-f59e0b?style=flat-square">
  <img alt="38 languages" src="https://img.shields.io/badge/languages-38-1e293b?style=flat-square">
  <br>
  <img alt="Platform: Linux" src="https://img.shields.io/badge/platform-Linux-2ea44f?style=flat-square&logo=linux&logoColor=white">
  <a href="#roadmap"><img alt="Windows and macOS: in progress" src="https://img.shields.io/badge/Windows%20%7C%20macOS-in%20progress-lightgrey?style=flat-square"></a>
</p>

<p align="center">
  <a href="#quick-start"><b>Quick start</b></a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#translation-api">Translation API</a> ·
  <a href="#configuration">Configuration</a> ·
  <a href="#troubleshooting">Troubleshooting</a> ·
  <a href="#roadmap">Roadmap</a>
</p>

---

Can't find subtitles in your language? local-subs makes them, at home. It takes the subtitles that exist for whatever you play in [Stremio](https://www.stremio.com) and translates it on your own graphics card with [Hy-MT2](https://huggingface.co/tencent/Hy-MT2-7B-GGUF), a translation model, with one track for each language it found (*English → Hebrew*, *Spanish → Hebrew*, …). Nothing is sent to an online translation service, and there are no API keys, accounts or per-use costs.

- 🎬 **A translated track for every movie and episode**, on TV, phone, desktop or Stremio Web.
- 🧠 **Translates with context**, so gender, plurals and pronouns come out right.
- ⚡ **Watch while it works.** The lines done so far show right away; finished subtitles are saved for next time.
- 🏠 **Your hardware, one command.** NVIDIA, AMD or Intel GPU, detected and tuned automatically.
- 🌍 **At home or away**, through the VPN you already use.

<p align="center">
  <img src="docs/images/configure.png" alt="The addon's configure page: pick a language and install it in Stremio" width="400">
</p>

## Quick start

### What you need

A computer with:
- **Linux** (Ubuntu or Debian for the automatic install);
- **a GPU with 6 GB of memory or more**: NVIDIA, AMD or Intel;
- **10 GB of free disk**.

This is the **GPU computer**. Stremio can run on it, or on your TV, phone or laptop.

### 1. Install

On the GPU computer:

```bash
sudo apt install -y git
git clone https://github.com/yuvalrubinil/local_subs.git local-subs
cd local-subs
./setup.sh
```

It asks one question:

| Choose | If you watch Stremio… |
|---|---|
| **a** | on this same computer |
| **b** | on other devices at home (TV, phone, laptop) |
| **c** | at home and away, through your VPN (see [Using your VPN](#using-your-vpn)) |

Then it installs everything that's missing (Docker, and the GPU driver if needed) and starts local-subs. The first time takes a while: it downloads the translation model (about 4.6 GB).

- **If it asks you to restart** (to install the NVIDIA driver): restart, then run `./setup.sh` again.
- **At the end it prints the link to open**, for example:
  ```
  Done. Now add the addon to Stremio:
    1. Open on any device at home:  https://192-168-1-10.local-ip.sh:7000/configure
  ```

### 2. Add the addon to Stremio

1. On the device where you watch Stremio, open the link from step 1.
2. Pick the language to translate into. Leave the other fields empty.
3. Install:
   - **Stremio app:** press **Install in Stremio**, then **Install** in Stremio.
   - **Stremio Web or a TV:** copy the address under the button. In Stremio, go to **Addons**, paste it into the search box at the top, and press **Install**.

Do this once: every device signed in to your Stremio account gets the addon.

If Chrome or Edge asks whether `web.stremio.com` can access devices on your local network, choose **Allow**.

### 3. Watch

Play a movie or an episode, open the subtitles menu, and pick your language.

The first time, translation takes a few minutes. Lines that aren't ready yet show in English. Pick the track again a bit later for the full translation. After that, it loads at once.

### Using your VPN

To watch away from home, use any VPN that connects your devices to the GPU computer: Tailscale, ZeroTier, WireGuard, NetBird, Headscale, OpenVPN, and others.

1. **Connect the GPU computer to your VPN** before running `./setup.sh`: install the VPN's app or client on it and sign in, the same way as on your phone or laptop.
2. **Run `./setup.sh` and choose `c`.** It finds the VPN and prints its link, for example `https://100-64-0-5.local-ip.sh:7000/configure`. That's the GPU computer's address on the VPN, with dashes instead of dots.
3. **Connect the devices you watch on to the same VPN**, and install the addon from that link (step 2).

The VPN link works at home too, so it's the only one you need. If you set up the VPN later, run `./setup.sh` again to get the link.

### Everyday commands

Run these on the GPU computer, in the `local-subs` folder:

| To | Run |
|---|---|
| Stop (frees the GPU) / start again | `docker compose stop` / `docker compose start` |
| Update | `git pull && ./setup.sh` |
| See what it's doing | `docker compose logs -f addon` |
| Uninstall, including the model and saved subtitles | `docker compose down -v --rmi all` |

## How it works

```
 Stremio ──► addon ──────────► api ──────────► llm (llama.cpp + Hy-MT2 7B, on your GPU)
             │ finds the English subtitle on OpenSubtitles,
             │ has it translated 8 lines at a time, serves the result
```

All three run in Docker on the GPU computer: the addon on port `7000` (HTTPS), the API on `8080`, and the model server internally. When you press play, the addon picks the best English subtitle, preferring one that matches your video file, and starts translating right away. It also lists a track for every other language OpenSubtitles has, labeled with it, for example *Spanish → Hebrew*; those start translating when you select them. The finished file is saved for next time.

<details>
<summary><b>Why the <code>local-ip.sh</code> address?</b></summary>

Stremio only installs addons over HTTPS, except at `127.0.0.1`. [local-ip.sh](https://local-ip.sh) is a free public service:
- the name `192-168-1-10.local-ip.sh` points to `192.168.1.10`;
- it publishes a valid HTTPS certificate for these names.

The addon downloads that certificate and renews it automatically. The subtitles themselves only travel between your devices and your server. The certificate's key is public, so keep the addon on your home network or VPN; **don't expose it to the internet**.
</details>

<details>
<summary><b>What the installers do</b></summary>

- **`setup.sh`** prepares the computer for the setup you chose: Docker; on NVIDIA GPUs, the driver and container toolkit; for setup `a`, the Stremio app. It doesn't install a VPN; with setup `c`, it finds yours. Then it runs `install.sh`. Steps already done are skipped. Options: `--dry-run`, `--setup a|b|c`, `--yes`.
- **`install.sh`** detects the GPU, picks llama.cpp's CUDA build (NVIDIA) or Vulkan build (AMD and Intel), and tunes the settings to the GPU's memory: 2, 4 or 8 lines at once, for under 6 GB, 6–10 GB, or more. With several GPUs, it uses the dedicated one with the most memory. It saves its choices in `.env`, starts everything, and prints an addon link for each network. Options: `--dry-run`, `--backend cuda|vulkan`.
</details>

## Supported languages

Arabic · Bengali · Burmese · Cantonese · Chinese (Simplified) · Chinese (Traditional) · Czech · Dutch · English · Filipino · French · German · Gujarati · Hebrew · Hindi · Indonesian · Italian · Japanese · Kazakh · Khmer · Korean · Malay · Marathi · Mongolian · Persian · Polish · Portuguese · Russian · Spanish · Tamil · Telugu · Thai · Tibetan · Turkish · Ukrainian · Urdu · Uyghur · Vietnamese

## Translation API

Any program on your network can use the model directly:

```bash
curl -X POST http://<server-ip>:8080/translate \
  -H 'Content-Type: application/json' \
  -d '{"texts": ["Hello, how are you?", "See you tomorrow."], "target_lang": "he"}'
```

```json
{"translations": ["שלום, מה שלומך?", "נתראה מחר."], "target_lang": "he", "source_lang": null, "model": "Hy-MT2-7B-Q4_K_M"}
```

- **`POST /translate`:** send `texts` (a list) or `text`, plus `target_lang`, and optionally `source_lang` and `"context": true`. With `context`, the texts are treated as consecutive lines, such as subtitles, and translated together in small groups.
- **Other endpoints:** `GET /health`, `GET /languages`, and interactive docs at `GET /docs`.
- **Language codes:** `he`, `en`, `zh-Hant`, … and Stremio's `heb`, `eng`, … are accepted.

## Configuration

Edit `.env` in the `local-subs` folder, then run `docker compose up -d`.

| Variable | Default | Meaning |
|---|---|---|
| `ADDON_SOURCE_LANGS` | `eng` | Subtitle languages to translate from, in order of preference, e.g. `eng,spa` |
| `ADDON_SOURCE_FALLBACK` | `true` | Also offer a track from every other language OpenSubtitles has, each labeled with its source, e.g. *Spanish → Hebrew* |
| `ADDON_PORT` / `API_PORT` | `7000` / `8080` | Ports of the addon and the API |
| `API_KEY` | *(empty)* | If set, API requests must send it in an `X-API-Key` header |
| `ADDON_TLS` | `local-ip` | `off`: plain HTTP, for Stremio on the GPU computer only |
| `ADDON_MAX_JOBS` | `2` | Subtitle files translated at the same time |
| `MODEL_HF_REPO` / `MODEL_HF_FILE` | `tencent/Hy-MT2-7B-GGUF` / `Hy-MT2-7B-Q4_K_M.gguf` | The model |
| `LLM_PARALLEL` / `CTX_SIZE` | set by `install.sh` | Lines translated at once / context size |

On the addon's configure page, **Translation API address** is only for setups where the addon and the API run on different computers. Leave it empty otherwise.

## Troubleshooting

| Problem | Fix |
|---|---|
| The link doesn't open | **Away from home:** connect the device to the VPN. **At home:** your router may block `local-ip.sh` names ("DNS rebinding protection"); allow `local-ip.sh` in the router settings. |
| Stremio refuses to install the addon | Use the `https://…local-ip.sh…` address, not `http://<ip>`. |
| No translated track for a video | OpenSubtitles has no subtitle for it in a language the model knows. Subtitles built into the video can't be used: Stremio doesn't give them to addons. |
| The track says "unknown subtitle" | Close the video and play it again. |
| It stopped working after the GPU computer got a new IP | Run `./setup.sh` again and install the addon from the new link. Reserve a fixed IP in your router, or use the VPN link. |
| NVIDIA driver or toolkit missing | Run `./setup.sh`; it installs them on Ubuntu. |
| `ERROR: no supported GPU found` in the logs | Docker can't see the GPU. Run `./install.sh` and read its warnings. In a VM or LXC, pass the GPU through. |

## Roadmap

- [ ] **Windows**: a native mode without Docker, using llama.cpp's Vulkan build (winget) for NVIDIA, AMD and Intel GPUs.
- [ ] **macOS**: a native mode on Apple Silicon (M1 or newer), using llama.cpp from Homebrew on the Metal GPU.
- [ ] **CI** on Linux, Windows and macOS.

Docker can't use the GPU on macOS, and on Windows only with NVIDIA cards, so both need a native mode. Want to help? Open an issue or a pull request.

## Contributing

Issues and pull requests are welcome.

```bash
python3 -m venv .venv && .venv/bin/pip install -e '.[dev]'
.venv/bin/pytest
```

The tests use fakes for llama.cpp, OpenSubtitles and the API, so they need no GPU. The code is in `src/api/` (translation API) and `src/addon/` (Stremio addon). The installers are `setup.sh` and `install.sh`.

## Credits

[Hy-MT2](https://huggingface.co/tencent/Hy-MT2-7B-GGUF) by Tencent · [llama.cpp](https://github.com/ggml-org/llama.cpp) · [OpenSubtitles](https://www.opensubtitles.org) · [local-ip.sh](https://local-ip.sh) · [Stremio](https://www.stremio.com)

local-subs is an independent project. It isn't affiliated with Stremio, OpenSubtitles or Tencent.
