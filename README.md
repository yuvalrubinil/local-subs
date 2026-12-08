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
  <img alt="Platform: Linux and Windows" src="https://img.shields.io/badge/platform-Linux%20%7C%20Windows-2ea44f?style=flat-square">
  <a href="#roadmap"><img alt="macOS: in progress" src="https://img.shields.io/badge/macOS-in%20progress-lightgrey?style=flat-square"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue?style=flat-square"></a>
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
- 🏠 **Your hardware, one command.** On Linux or Windows, with an NVIDIA, AMD or Intel GPU, detected and tuned automatically.
- 🌍 **At home or away**, through the VPN you already use.

<p align="center">
  <img src="docs/images/configure.png" alt="The addon's configure page: pick a language and install it in Stremio" width="400">
</p>

## Quick start

### What you need

A computer with:
- **Linux or Windows**;
- **a GPU with 6 GB of memory or more**: NVIDIA, AMD or Intel;
- **10 GB of free disk**.

This is the **GPU computer**. Stremio can run on it, or on your TV, phone or laptop.

| | Linux | Windows |
|---|---|---|
| **System** | Ubuntu or Debian for the automatic install | Windows 10 or 11, 64-bit |
| **How it runs** | In Docker | As ordinary programs, without Docker |
| **GPU driver** | The installer installs the NVIDIA driver on Ubuntu | Install the latest driver for your GPU yourself |
| **Starts** | With the computer | When you sign in to Windows |

### 1. Install

Do this on the GPU computer. Pick your system:

#### Linux

In a terminal:

```bash
sudo apt install -y git
git clone https://github.com/yuvalrubinil/local_subs.git local-subs
cd local-subs
./setup.sh
```

It installs Docker, and on NVIDIA GPUs the driver and container toolkit, if they're missing. If it asks you to restart (after installing the NVIDIA driver), restart, then run `./setup.sh` again.

#### Windows

In PowerShell or Command Prompt:

```bat
winget install --exact --id Git.Git
git clone https://github.com/yuvalrubinil/local_subs.git local-subs
cd local-subs
.\setup.cmd
```

No Git? Download the code as a ZIP from GitHub, unpack it, and double-click `setup.cmd`.

It installs Python if it's missing, and llama.cpp's Windows build for your GPU: CUDA for NVIDIA, Vulkan for AMD and Intel. With setups **b** and **c** it opens the addon's ports in Windows Firewall; Windows asks for permission once.

#### The one question it asks

On both systems, the installer asks how you watch:

| Choose | If you watch Stremio… |
|---|---|
| **a** | on this same computer |
| **b** | on other devices at home (TV, phone, laptop) |
| **c** | at home and away, through your VPN (see [Using your VPN](#using-your-vpn)) |

Then it installs what's missing and starts local-subs. The first time takes a while: it downloads the translation model (about 4.6 GB).

At the end it prints the link to open, for example:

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

1. **Connect the GPU computer to your VPN** before running the installer (`./setup.sh` on Linux, `.\setup.cmd` on Windows): install the VPN's app or client on it and sign in, the same way as on your phone or laptop.
2. **Run the installer and choose `c`.** It finds the VPN and prints its link, for example `https://100-64-0-5.local-ip.sh:7000/configure`. That's the GPU computer's address on the VPN, with dashes instead of dots.
3. **Connect the devices you watch on to the same VPN**, and install the addon from that link (step 2).

The VPN link works at home too, so it's the only one you need. If you set up the VPN later, run the installer again to get the link.

### Everyday commands

Run these on the GPU computer, in the `local-subs` folder.

**Linux** (in a terminal):

| To | Run |
|---|---|
| Stop (frees the GPU) / start again | `docker compose stop` / `docker compose start` |
| Update | `git pull && ./setup.sh` |
| See what it's doing | `docker compose logs -f addon` |
| Uninstall | `./uninstall.sh` (see [Uninstall](#uninstall)) |

**Windows** (in Command Prompt or PowerShell):

| To | Run |
|---|---|
| Stop (frees the GPU) / start again | `.\local-subs stop` / `.\local-subs start` |
| Is it running? | `.\local-subs status` |
| Update | `git pull`, then `.\setup.cmd` |
| See what it's doing | `.\local-subs logs` (or `logs addon` to follow one) |
| Uninstall | `.\uninstall.cmd` (see [Uninstall](#uninstall)) |

### Uninstall

One command removes everything local-subs put on the computer: the programs, the translation model, the saved subtitles, the logs, the settings, and the `local-subs` folder itself. Run it on the GPU computer, in the `local-subs` folder.

**Linux:**

```bash
./uninstall.sh
```

**Windows** (in Command Prompt or PowerShell):

```bat
.\uninstall.cmd
```

It asks once before it starts. Then it asks about each program the installer may have added, and keeps it unless you say yes: Docker, the NVIDIA Container Toolkit and the Stremio app on Linux; the Stremio app and Python on Windows. Removing Docker deletes **all** your Docker containers, images and volumes, not only those of local-subs.

| Option (Linux / Windows) | What it does |
|---|---|
| `--purge` / `-Purge` | Also removes those programs, without asking about each |
| `--yes` / `-Yes` | Doesn't ask anything, and keeps those programs |
| `--dry-run` / `-DryRun` | Only shows what it would remove |

It never removes the GPU driver or Git: other programs use them.

**One step is left, in Stremio:** go to **Addons**, find **Local Subs**, and press **Uninstall**. Do it once, on any device signed in to your account.

On Windows, the empty `local-subs` folder can stay behind when the terminal is open in it. Close the terminal and delete the folder.

<details>
<summary><b>Uninstall by hand on Linux</b></summary>

In the `local-subs` folder:

```bash
# Containers, the model, the saved subtitles, and the images built for local-subs
docker compose down -v --rmi all --remove-orphans
# The images those were built from (an error for one you don't have is fine)
docker image rm ghcr.io/ggml-org/llama.cpp:server-cuda ghcr.io/ggml-org/llama.cpp:server-vulkan python:3.12-slim
# Docker's build cache. This clears it for your other Docker projects too.
docker builder prune -af
# The code and the settings
cd .. && rm -rf local-subs
```

The installer may also have installed the programs below. Remove one only if you don't use it for anything else.

| Installed | Remove with |
|---|---|
| Stremio app (setup **a**) | `flatpak uninstall --delete-data com.stremio.Stremio` |
| NVIDIA Container Toolkit | `sudo apt purge nvidia-container-toolkit`<br>`sudo rm -f /etc/apt/sources.list.d/nvidia-container-toolkit.list /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg`<br>If you keep Docker, also delete the `nvidia` entry under `runtimes` in `/etc/docker/daemon.json` and run `sudo systemctl restart docker`. |
| Docker | `sudo apt purge docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras`<br>`sudo rm -rf /var/lib/docker /var/lib/containerd /etc/docker`<br>`sudo rm -f /etc/apt/sources.list.d/docker.* /etc/apt/keyrings/docker.*`<br>`sudo gpasswd -d "$USER" docker`<br>This deletes **all** your Docker containers, images and volumes, not only those of local-subs. |
| Git, curl, flatpak | `sudo apt purge git curl flatpak` |

Leave the NVIDIA driver installed: your screen uses it too.

</details>

<details>
<summary><b>Uninstall by hand on Windows</b></summary>

In PowerShell, in the `local-subs` folder:

```powershell
# Stop local-subs
.\local-subs stop
# Don't start it when you sign in
Remove-Item "$([Environment]::GetFolderPath('Startup'))\local-subs.lnk" -ErrorAction SilentlyContinue
# The firewall rule (Windows asks for permission)
Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile -Command "Remove-NetFirewallRule -DisplayName local-subs"'
# Downloaded Python packages kept by pip
.\.venv\Scripts\python.exe -m pip cache purge
# The code, the settings, llama.cpp, the model, the saved subtitles and the logs
cd ..
Remove-Item -Recurse -Force local-subs
```

The installer may also have installed the programs below. Remove one only if you don't use it for anything else.

| Installed | Remove with |
|---|---|
| Stremio app (setup **a**) | `winget uninstall --exact --id Stremio.Stremio` |
| Python 3.12 | `winget uninstall --exact --id Python.Python.3.12` |
| Git | `winget uninstall --exact --id Git.Git` |

</details>

## How it works

```
 Stremio ──► addon ──────────► api ──────────► llm (llama.cpp + Hy-MT2 7B, on your GPU)
             │ finds the English subtitle on OpenSubtitles,
             │ has it translated 8 lines at a time, serves the result
```

All three run on the GPU computer, in Docker on Linux and as ordinary programs on Windows: the addon on port `7000` (HTTPS), the API on `8080`, and the model server internally. When you press play, the addon picks the best English subtitle, preferring one that matches your video file, and starts translating right away. It also lists a track for every other language OpenSubtitles has, labeled with it, for example *Spanish → Hebrew*; those start translating when you select them. The finished file is saved for next time.

<details>
<summary><b>Why the <code>local-ip.sh</code> address?</b></summary>

Stremio only installs addons over HTTPS, except at `127.0.0.1`. [local-ip.sh](https://local-ip.sh) is a free public service:
- the name `192-168-1-10.local-ip.sh` points to `192.168.1.10`;
- it publishes a valid HTTPS certificate for these names.

The addon downloads that certificate and renews it automatically. The subtitles themselves only travel between your devices and your server. The certificate's key is public, so keep the addon on your home network or VPN; **don't expose it to the internet**.
</details>

<details>
<summary><b>What the installers do</b></summary>

- **`setup.sh`** prepares the computer for the setup you chose: Docker; on NVIDIA GPUs, the driver and container toolkit; for setup `a`, the Stremio app. It doesn't install a VPN; with setup `c`, it finds yours. Then it runs `linux/install.sh`. Steps already done are skipped. Options: `--dry-run`, `--setup a|b|c`, `--yes`.
- **`linux/install.sh`** detects the GPU, picks llama.cpp's CUDA build (NVIDIA) or Vulkan build (AMD and Intel), and tunes the settings to the GPU's memory: 2, 4 or 8 lines at once, for under 6 GB, 6–10 GB, or more. With several GPUs, it uses the dedicated one with the most memory. It saves its choices in `.env`, starts everything, and prints an addon link for each network. Options: `--dry-run`, `--backend cuda|vulkan`.
- **`setup.cmd`** (Windows) runs `windows/setup.ps1`, which does both jobs without Docker. It installs Python if it's missing, puts the API and the addon in `.venv`, and downloads llama.cpp's newest Windows build for the GPU into `.runtime`: CUDA for NVIDIA, the newest version the driver supports, and Vulkan for AMD and Intel. It tunes the settings to the GPU's memory the same way and saves them in `.env`. For setups `b` and `c` it adds a `local-subs` rule to Windows Firewall; for setup `a` it offers to install the Stremio app. It adds a shortcut to the Startup folder, starts everything, and prints the addon link. Options: `-DryRun`, `-Setup a|b|c`, `-Yes`, `-Backend cuda|vulkan`.
- **`local-subs.cmd`** (Windows) starts and stops the three programs, and restarts any that stops. The model, the logs and the saved subtitles are in `.runtime`.
- **`uninstall.sh`** and **`uninstall.cmd`** undo all of it: see [Uninstall](#uninstall). Options: `--dry-run`, `--yes`, `--purge` (on Windows: `-DryRun`, `-Yes`, `-Purge`).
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

Edit `.env` in the `local-subs` folder, then run `docker compose up -d` (Linux) or `.\local-subs restart` (Windows).

| Variable | Default | Meaning |
|---|---|---|
| `ADDON_SOURCE_LANGS` | `eng` | Subtitle languages to translate from, in order of preference, e.g. `eng,spa` |
| `ADDON_SOURCE_FALLBACK` | `true` | Also offer a track from every other language OpenSubtitles has, each labeled with its source, e.g. *Spanish → Hebrew* |
| `ADDON_PORT` / `API_PORT` | `7000` / `8080` | Ports of the addon and the API |
| `API_KEY` | *(empty)* | If set, API requests must send it in an `X-API-Key` header |
| `ADDON_TLS` | `local-ip` | `off`: plain HTTP, for Stremio on the GPU computer only |
| `ADDON_MAX_JOBS` | `2` | Subtitle files translated at the same time |
| `MODEL_HF_REPO` / `MODEL_HF_FILE` | `tencent/Hy-MT2-7B-GGUF` / `Hy-MT2-7B-Q4_K_M.gguf` | The model |
| `LLM_PARALLEL` / `CTX_SIZE` | set by the installer | Lines translated at once / context size |

On the addon's configure page, **Translation API address** is only for setups where the addon and the API run on different computers. Leave it empty otherwise.

## Troubleshooting

| Problem | Fix |
|---|---|
| The link doesn't open | **Away from home:** connect the device to the VPN. **At home:** your router may block `local-ip.sh` names ("DNS rebinding protection"); allow `local-ip.sh` in the router settings. |
| Stremio refuses to install the addon | Use the `https://…local-ip.sh…` address, not `http://<ip>`. |
| No translated track for a video | OpenSubtitles has no subtitle for it in a language the model knows. Subtitles built into the video can't be used: Stremio doesn't give them to addons. |
| The track says "unknown subtitle" | Close the video and play it again. |
| It stopped working after the GPU computer got a new IP | Run the installer again and install the addon from the new link. Reserve a fixed IP in your router, or use the VPN link. |
| NVIDIA driver or toolkit missing | **Linux:** run `./setup.sh`; it installs them on Ubuntu. **Windows:** install the driver from [nvidia.com/drivers](https://www.nvidia.com/drivers), then run `.\setup.cmd` again. |
| `ERROR: no supported GPU found` in the logs (Linux) | Docker can't see the GPU. Run `./linux/install.sh` and read its warnings. In a VM or LXC, pass the GPU through. |
| `no supported GPU found` in `.\local-subs logs` (Windows) | llama.cpp can't see the GPU. Install the latest driver for it, restart, and run `.\setup.cmd` again. |
| Other devices can't open the link (Windows) | Windows Firewall is blocking them. Run `.\setup.cmd` again and accept the permission prompt. If you changed the ports in `.env`, delete the `local-subs` firewall rule first. |

## Roadmap

- [x] **Windows**: a native mode without Docker, using llama.cpp's Windows builds (CUDA for NVIDIA, Vulkan for AMD and Intel).
- [ ] **macOS**: a native mode on Apple Silicon (M1 or newer), using llama.cpp from Homebrew on the Metal GPU.
- [x] **CI** on Linux and Windows: the tests run on every push and pull request.
- [ ] **CI** on macOS, with the native mode.

Docker can't use the GPU on macOS, so it needs a native mode, like Windows has. Want to help? Open an issue or a pull request.

## Contributing

Issues and pull requests are welcome.

```bash
python3 -m venv .venv && .venv/bin/pip install -e '.[dev]'
.venv/bin/pytest
```

The tests use fakes for llama.cpp, OpenSubtitles and the API, so they need no GPU. The code is in `src/api/` (translation API) and `src/addon/` (Stremio addon). Each platform's installer and run scripts are in their own folder: `linux/` (shell scripts and the Docker files) and `windows/` (PowerShell scripts). `setup.sh`, `setup.cmd` and `local-subs.cmd` at the top only start them.

## Credits

[Hy-MT2](https://huggingface.co/tencent/Hy-MT2-7B-GGUF) by Tencent · [llama.cpp](https://github.com/ggml-org/llama.cpp) · [OpenSubtitles](https://www.opensubtitles.org) · [local-ip.sh](https://local-ip.sh) · [Stremio](https://www.stremio.com)

local-subs is an independent project. It isn't affiliated with Stremio, OpenSubtitles or Tencent.

## License

The code of local-subs is under the [MIT License](LICENSE).

The translation model isn't part of this repository and isn't covered by that license. The installer downloads it from Hugging Face, and Tencent's own license applies to it: read it on the [model page](https://huggingface.co/tencent/Hy-MT2-7B-GGUF) before you use it.
