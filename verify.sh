#!/usr/bin/env bash
#
# verify.sh — check that the seeed-2mic-cpu-master overlay works.
#
# Run after reboot:  ./verify.sh          (sudo not required, but harmless)
#
set -uo pipefail

info() { printf "\033[36mℹ️  %s\033[0m\n" "$*"; }
ok()   { printf "\033[32m✔ %s\033[0m\n" "$*"; }
warn() { printf "\033[33m⚠️  %s\033[0m\n" "$*"; }
err()  { printf "\033[31m✖ %s\033[0m\n" "$*"; }

fail=0

echo "── 1. sound card registered?"
if aplay -l 2>/dev/null | grep -qi "seeed2micvoicec"; then
    aplay -l | grep -i "seeed2micvoicec"
    ok "card found"
else
    err "card 'seeed2micvoicec' NOT in aplay -l — is dtoverlay=seeed-2mic-cpu-master active? (check /boot/firmware/config.txt)"
    fail=1
fi

echo "── 2. codec probed on I2C?"
if sudo dmesg 2>/dev/null | grep -qi "wm8960"; then
    sudo dmesg | grep -i "wm8960" | grep -v "dummy regulator" | head -3
    ok "wm8960 messages present"
    # 6.18 failure mode that must NOT appear:
    if sudo dmesg | grep -qiE "fifo clear|no mclk configured"; then
        err "clock failure still present (FIFO clear / No MCLK) — overlay not active or still broken?"
        fail=1
    else
        ok "no 'FIFO clear'/'No MCLK' errors"
    fi
else
    err "no wm8960 messages in dmesg — codec not detected (HAT seating? I2C?)"
    fail=1
fi

echo "── 3. capture 5 s and play back (loopback test — listen on the HAT's 3.5 mm jack!)"
if arecord -D plughw:CARD=seeed2micvoicec -f S16_LE -r 16000 -d 5 -t wav /tmp/seeed-verify.wav 2>/dev/null; then
    peak=$(sox /tmp/seeed-verify.wav -n stat 2>&1 | awk '/Maximum amplitude/{print $3}')
    if [[ -n "${peak}" && "${peak}" != "0.000000" ]]; then
        ok "recorded audio, peak amplitude ${peak}"
    else
        warn "recording went through but looks like silence (peak=${peak:-unknown}) — check capture mixer levels (alsamixer -c seeed2micvoicec, F4)"
    fi
    info "playing back …"
    if timeout 15 aplay -D plughw:CARD=seeed2micvoicec /tmp/seeed-verify.wav 2>/dev/null; then
        ok "playback completed (this exact call hung before the fix)"
    else
        err "playback failed or hung"
        fail=1
    fi
else
    err "recording failed"
    fail=1
fi

echo
if [[ $fail -eq 0 ]]; then
    ok "all good — if anything sounded silent, run: alsamixer -c seeed2micvoicec  (unmute/raise Playback, Headphone, Output Mixer PCM, Capture/Input boost) and persist with: sudo alsactl store"
else
    warn "at least one check failed — see notes above."
fi
exit $fail
