#!/usr/bin/env bash
#
# install.sh — install the seeed-2mic-cpu-master device tree overlay
# on Raspberry Pi OS (tested on Trixie, rpi kernel 6.18.x).
#
# Run:  sudo ./install.sh
#
set -euo pipefail

OVERLAY_SRC="$(dirname "$0")/seeed-2mic-cpu-master-overlay.dts"
OVERLAY_NAME="seeed-2mic-cpu-master"
OVERLAY_DST="/boot/firmware/overlays/${OVERLAY_NAME}.dtbo"
CONFIG="/boot/firmware/config.txt"

info()  { printf "\033[36mℹ️  %s\033[0m\n" "$*"; }
ok()    { printf "\033[32m✔ %s\033[0m\n" "$*"; }
warn()  { printf "\033[33m⚠️  %s\033[0m\n" "$*"; }
die()   { printf "\033[31m✖ %s\033[0m\n" "$*"; exit 1; }

[[ $EUID -eq 0 ]] || die "Please run as root (sudo ./install.sh)"

# --- 1. prerequisites ---------------------------------------------------------
if ! command -v dtc >/dev/null 2>&1; then
    info "device-tree-compiler missing — installing"
    apt-get update -qq && apt-get install -y device-tree-compiler
fi
[[ -d /boot/firmware/overlays ]] || die "/boot/firmware/overlays not found — is this a Raspberry Pi OS image?"

# --- 2. compile ---------------------------------------------------------------
info "Compiling ${OVERLAY_SRC}"
dtc -@ -I dts -O dtb -o "/tmp/${OVERLAY_NAME}.dtbo" "${OVERLAY_SRC}"
cp "/tmp/${OVERLAY_NAME}.dtbo" "${OVERLAY_DST}"
ok "Overlay installed to ${OVERLAY_DST}"

# --- 3. adjust config.txt -----------------------------------------------------
cp -n "${CONFIG}" "${CONFIG}.bak.$(date +%Y%m%d_%H%M%S)" || true
info "config.txt backed up"

# disable legacy / conflicting overlays (comment them, never delete)
for legacy in "respeaker-2mic-v1_0" "i2s-mmap" "nospi10"; do
    if grep -qE "^dtoverlay=${legacy}" "${CONFIG}"; then
        sed -i "s/^dtoverlay=${legacy}/#dtoverlay=${legacy} # disabled by ${OVERLAY_NAME} installer/" "${CONFIG}"
        warn "disabled legacy overlay: ${legacy}"
    fi
done

if grep -qE "^dtoverlay=${OVERLAY_NAME}" "${CONFIG}"; then
    ok "dtoverlay=${OVERLAY_NAME} already present in config.txt"
else
    echo "dtoverlay=${OVERLAY_NAME}" >> "${CONFIG}"
    ok "added dtoverlay=${OVERLAY_NAME} to config.txt"
fi

if grep -qE "^dtparam=i2s=off" "${CONFIG}"; then
    warn "found 'dtparam=i2s=off' — this overlay enables &i2s itself, but consider removing that line"
fi

# --- 4. reboot ----------------------------------------------------------------
echo
ok "Installation complete. A reboot is required."
read -r -p "Reboot now? [y/N] " ans
if [[ "${ans}" == "y" || "${ans}" == "Y" ]]; then
    reboot
else
    info "Please reboot manually, then run ./verify.sh"
fi
