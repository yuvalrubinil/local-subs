#!/usr/bin/env bash
# Sets this computer up for local-subs from scratch, then installs it.
# Asks which setup you want and installs only what is missing for it:
# Docker, the NVIDIA driver and container toolkit, the Stremio app.
# Steps that are already done are skipped, so it is safe to run again.
#
#   ./setup.sh                    ask and install
#   ./setup.sh --setup b          choose the setup: a (one computer), b (home server),
#                                 c (home server, used from anywhere through a VPN)
#   ./setup.sh --yes              accept the default answers
#   ./setup.sh --dry-run          only show what it would do
#
# ./setup.sh in the folder above starts this script. It works from that folder.
set -euo pipefail
cd "$(dirname "$0")/.."

SETUP=""; YES=0; DRY_RUN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --setup) SETUP="$(printf '%s' "${2:-}" | tr 'ABC' 'abc')"; shift ;;
        --yes|-y) YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
case "$SETUP" in ""|a|b|c) ;; *) echo "--setup must be a, b or c" >&2; exit 2 ;; esac

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m  ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Runs a command, or only prints it in a dry run.
run() {
    if [ "$DRY_RUN" = 1 ]; then printf '    would run: %s\n' "$*"; else "$@"; fi
}
run_sh() {
    if [ "$DRY_RUN" = 1 ]; then printf '    would run: %s\n' "$1"; else bash -c "$1"; fi
}

# ask "Question?" Y|N  -> returns 0 for yes
ask() {
    local default="$2" answer
    if [ "$YES" = 1 ] || [ ! -r /dev/tty ]; then [ "$default" = Y ]; return; fi
    local hint="[Y/n]"; [ "$default" = N ] && hint="[y/N]"
    read -r -p "$1 $hint " answer < /dev/tty || answer=""
    answer="${answer:-$default}"
    [[ "$answer" =~ ^[Yy] ]]
}

SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO="sudo"
USER="${USER:-$(id -un)}"
. /etc/os-release 2>/dev/null || true
distro="${ID:-linux} ${ID_LIKE:-}"
has_apt=0; command -v apt-get >/dev/null && has_apt=1
is_ubuntu=0; [[ "$distro" == *ubuntu* ]] && is_ubuntu=1
need_apt() {
    [ "$has_apt" = 1 ] || die "$1 has to be installed by hand on ${PRETTY_NAME:-this system}: $2  Then run ./setup.sh again."
}
apt_install() {
    need_apt "$*" "install the packages: $*."
    run $SUDO apt-get update -qq
    run $SUDO apt-get install -y "$@"
}

[ "$(uname -s)" = Linux ] || die "The GPU computer must run Linux or Windows (run setup.cmd there). Stremio itself can run on any device."
[ "$DRY_RUN" = 1 ] && info "Dry run: nothing will be changed."

# ------------------------------------------------------------------ 1. setup
env_value() { [ -f .env ] && { grep -E "^$1=" .env || true; } | tail -n1 | cut -d= -f2; }
[ -n "$SETUP" ] || SETUP="$(env_value SETUP || true)"
if [ -z "$SETUP" ]; then
    echo
    bold "Which setup do you want?"
    echo "  a) One computer: this computer translates, and you watch Stremio on it too"
    echo "  b) Home server:  this computer translates, you watch on other devices at home"
    echo "  c) Home server, used from anywhere: like b, plus devices away from home through"
    echo "     the VPN you use (Tailscale, ZeroTier, WireGuard, NetBird, ...)"
    if [ "$YES" = 1 ] || [ ! -r /dev/tty ]; then
        SETUP=b
    else
        while :; do
            read -r -p "Choose a, b or c [b]: " SETUP < /dev/tty || SETUP=""
            SETUP="$(printf '%s' "${SETUP:-b}" | tr 'ABC' 'abc')"
            case "$SETUP" in a|b|c) break ;; esac
        done
    fi
fi
case "$SETUP" in
    a) info "Setup a: one computer" ;;
    b) info "Setup b: home server" ;;
    c) info "Setup c: home server, used from anywhere through a VPN" ;;
esac

command -v curl >/dev/null || apt_install curl ca-certificates

# ------------------------------------------------------------------ 2. GPU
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
other_gpu=0; { [ "$has_amd" = 1 ] || [ "$has_intel" = 1 ]; } && other_gpu=1
[ "$has_nvidia" = 1 ] || [ "$other_gpu" = 1 ] \
    || die "No NVIDIA, AMD or Intel GPU found. local-subs needs a GPU (there is no CPU mode)."
info "GPU: $( [ $has_nvidia = 1 ] && printf 'NVIDIA ' )$( [ $has_amd = 1 ] && printf 'AMD ' )$( [ $has_intel = 1 ] && printf 'Intel' )"

# ------------------------------------------------------------------ 3. Docker
NEED_SG=0
if command -v docker >/dev/null; then
    ok "Docker is installed"
else
    info "Installing Docker"
    run_sh "curl -fsSL https://get.docker.com | $SUDO sh"
fi
if ! docker compose version >/dev/null 2>&1 && command -v docker >/dev/null; then
    info "Installing Docker Compose"
    apt_install docker-compose-plugin
fi
if command -v systemctl >/dev/null && ! systemctl is-active --quiet docker 2>/dev/null; then
    run $SUDO systemctl enable --now docker
fi
if [ "$(id -u)" -ne 0 ] && ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
    info "Letting $USER use Docker without sudo"
    run $SUDO usermod -aG docker "$USER"
    NEED_SG=1
else
    ok "$USER can use Docker"
fi

# ------------------------------------------------------------------ 4. NVIDIA
docker_cmd() { if [ "$NEED_SG" = 1 ]; then $SUDO docker "$@"; else docker "$@"; fi; }
if [ "$has_nvidia" = 1 ]; then
    if command -v nvidia-smi >/dev/null && nvidia-smi >/dev/null 2>&1; then
        ok "NVIDIA driver works"
        if docker_cmd info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"' \
            || ls /etc/cdi/nvidia*.yaml /var/run/cdi/nvidia*.yaml >/dev/null 2>&1; then
            ok "Docker can use the NVIDIA GPU"
        else
            info "Installing the NVIDIA Container Toolkit, so Docker can use the GPU"
            need_apt "The NVIDIA Container Toolkit" "https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html"
            run_sh "curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | $SUDO gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg"
            run_sh "curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | $SUDO tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null"
            apt_install nvidia-container-toolkit
            run $SUDO nvidia-ctk runtime configure --runtime=docker
            run $SUDO systemctl restart docker
        fi
    else
        warn "This computer has an NVIDIA GPU, but its driver is not working."
        [ "$other_gpu" = 1 ] && echo "    Without it, local-subs uses the AMD/Intel GPU instead, which may be much slower."
        if ask "Install the NVIDIA driver now? It needs a restart afterwards." Y; then
            if [ "$is_ubuntu" = 1 ]; then
                run $SUDO ubuntu-drivers install
            else
                die "Install the NVIDIA driver for ${PRETTY_NAME:-your system} (https://www.nvidia.com/drivers), restart, then run ./setup.sh again."
            fi
            echo
            [ "$DRY_RUN" = 1 ] && { echo "    then: restart the computer and run ./setup.sh again"; exit 0; }
            bold "The NVIDIA driver is installed. Restart the computer, then run ./setup.sh again."
            echo "If Secure Boot is on, a blue screen asks you to enroll a key (MOK) during the restart:"
            echo "choose \"Enroll MOK\" and enter the password the installer asked you for."
            exit 0
        fi
        [ "$other_gpu" = 1 ] || die "local-subs needs the NVIDIA driver on this computer. Run ./setup.sh again to install it."
    fi
fi

# ------------------------------------------------------------------ 5. VPN
# Any VPN works: the addon only needs an address on the VPN that your devices can reach.
# This script doesn't install one; it finds the VPN this computer is connected to.
vpn_label() {
    case "$1" in
        tailscale*) echo "Tailscale" ;;
        zt*)        echo "ZeroTier" ;;
        wt*)        echo "NetBird" ;;
        wg*)        echo "WireGuard ($1)" ;;
        nebula*)    echo "Nebula" ;;
        tun*|tap*)  echo "VPN on $1" ;;
        *)          return 1 ;;
    esac
}
vpns=""   # lines of "label<TAB>address"
if [ "$SETUP" = c ]; then
    while read -r ifname addr; do
        [ -n "$addr" ] || continue
        label="$(vpn_label "$ifname")" || continue
        vpns+="$label"$'\t'"$addr"$'\n'
        ok "Connected to $label: $addr"
    done <<< "$(ip -4 -o addr show scope global 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $2, $4}' || true)"
    if [ -z "$vpns" ]; then
        warn "This computer doesn't seem to be connected to a VPN."
        echo "    To use the addon away from home, connect this computer to your VPN: install the VPN's"
        echo "    app or client here and sign in, the same way as on your phone or laptop. Then run"
        echo "    ./setup.sh again, and it prints the VPN link. Until then, the home links work."
        ask "Continue without a VPN for now?" Y || exit 0
    fi
fi

# ------------------------------------------------------------------ 6. Stremio app
if [ "$SETUP" = a ]; then
    if command -v flatpak >/dev/null && flatpak info com.stremio.Stremio >/dev/null 2>&1; then
        ok "The Stremio app is installed"
    elif ask "Install the Stremio app on this computer? (Otherwise use Stremio Web in the browser.)" Y; then
        command -v flatpak >/dev/null || apt_install flatpak
        run $SUDO flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
        info "Installing Stremio (the first Flatpak app takes a while: it also downloads shared runtimes)"
        run $SUDO flatpak install -y --noninteractive flathub com.stremio.Stremio
    fi
fi

# ------------------------------------------------------------------ 7. local-subs
info "Installing local-subs"
if [ "$DRY_RUN" = 1 ]; then
    echo "    would run: ./linux/install.sh"
else
    if [ "$NEED_SG" = 1 ]; then
        # The new docker group applies to new logins only; use it for this run.
        sg docker -c "./linux/install.sh"
    else
        ./linux/install.sh
    fi
    if grep -qE '^SETUP=' .env; then
        sed -i "s/^SETUP=.*/SETUP=$SETUP/" .env
    else
        printf '\n# Chosen with ./setup.sh (a: one computer, b: home server, c: with a VPN)\nSETUP=%s\n' "$SETUP" >> .env
    fi
fi

# ------------------------------------------------------------------ 8. next steps
port="$(env_value ADDON_PORT || true)"; port="${port:-7000}"
lan_ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
case "$SETUP" in
    a) link="https://127-0-0-1.local-ip.sh:${port}/configure"; where="on this computer" ;;
    b) host="${lan_ip:-<this-computer-ip>}"
       link="https://${host//./-}.local-ip.sh:${port}/configure"; where="on any device at home" ;;
    c) first_vpn_ip="$(printf '%s' "$vpns" | head -n1 | cut -f2)"
       if [ -n "$first_vpn_ip" ]; then
           link="https://${first_vpn_ip//./-}.local-ip.sh:${port}/configure"
           where="on any device connected to $(printf '%s' "$vpns" | head -n1 | cut -f1), at home or away"
       else
           host="${lan_ip:-<this-computer-ip>}"
           link="https://${host//./-}.local-ip.sh:${port}/configure"; where="for now, on any device at home"
       fi ;;
esac
echo
bold "Done. Now add the addon to Stremio:"
echo "  1. Open $where:  $link"
echo "  2. Pick your language, leave \"Translation API address\" empty, and press Install"
echo "     (in Stremio Web: copy the address under the button and paste it into Stremio's Addons search)."
if [ "$SETUP" = c ]; then
    if [ -n "$vpns" ]; then
        echo "  Your phone, laptop or TV must be connected to the same VPN to reach this link."
        [ "$(printf '%s' "$vpns" | grep -c .)" -gt 1 ] && echo "  install.sh listed a link for each VPN above."
    else
        echo "  For away from home: connect this computer to your VPN, then run ./setup.sh again."
    fi
fi
[ "$NEED_SG" = 1 ] && echo "  Log out and back in once, so 'docker' commands work without sudo."
if [ "$SETUP" = a ] && [ "$DRY_RUN" = 0 ] && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; } \
    && command -v xdg-open >/dev/null; then
    xdg-open "$link" >/dev/null 2>&1 || true
fi
