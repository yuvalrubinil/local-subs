# Install guide

local-subs translates movie and TV subtitles into your language on your own computer's GPU, and shows them in [Stremio](https://www.stremio.com).

## What you need

A computer with:
- **Linux** (Ubuntu or Debian for the automatic install);
- **a GPU with 6 GB of memory or more**: NVIDIA, AMD or Intel;
- **10 GB of free disk**.

This is the **GPU computer**. Stremio can run on it, or on your TV, phone or laptop.

## 1. Install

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

Then it installs everything that's missing and starts local-subs. The first time takes a while: it downloads the translation model (about 4.6 GB).

- **If it asks you to restart** (to install the NVIDIA driver): restart, then run `./setup.sh` again.
- **At the end it prints the link to open**, for example:
  ```
  Done. Now add the addon to Stremio:
    1. Open on any device at home:  https://192-168-1-10.local-ip.sh:7000/configure
  ```

## 2. Add the addon to Stremio

1. On the device where you watch Stremio, open the link from step 1.
2. Pick the language to translate into. Leave the other fields empty.
3. Install:
   - **Stremio app:** press **Install in Stremio**, then **Install** in Stremio.
   - **Stremio Web or a TV:** copy the address under the button. In Stremio, go to **Addons**, paste it into the search box at the top, and press **Install**.

Do this once: every device signed in to your Stremio account gets the addon.

If Chrome or Edge asks whether `web.stremio.com` can access devices on your local network, choose **Allow**.

## 3. Watch

Play a movie or an episode, open the subtitles menu, and pick your language.

The first time, translation takes a few minutes. Lines that aren't ready yet show in English. Pick the track again a bit later for the full translation. After that, it loads at once.

## Using your VPN

To watch away from home, use any VPN that connects your devices to the GPU computer: Tailscale, ZeroTier, WireGuard, NetBird, Headscale, OpenVPN, and others.

1. **Connect the GPU computer to your VPN** before running `./setup.sh`: install the VPN's app or client on it and sign in, the same way as on your phone or laptop.
2. **Run `./setup.sh` and choose `c`.** It finds the VPN and prints its link, for example `https://100-64-0-5.local-ip.sh:7000/configure`. That's the GPU computer's address on the VPN, with dashes instead of dots.
3. **Connect the devices you watch on to the same VPN**, and install the addon from that link (step 2 above).

The VPN link works at home too, so it's the only one you need. If you set up the VPN later, run `./setup.sh` again to get the link.

## If something doesn't work

| Problem | Fix |
|---|---|
| The link doesn't open | Away from home: connect the device to the VPN. At home: your router may block `local-ip.sh` names ("DNS rebinding protection"); allow `local-ip.sh` in the router settings. |
| No translated track for a video | There is no English subtitle for it on OpenSubtitles. |
| The track says "unknown subtitle" | Close the video and play it again. |
| It stopped working after the GPU computer got a new IP | Run `./setup.sh` again and install the addon from the new link. Reserving a fixed IP in your router prevents this. |

To stop it: `docker compose stop`. To start it again: `docker compose start`. To update: `git pull && ./setup.sh`.

All settings and details are in the [README](README.md).
