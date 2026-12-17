# 🎙️ seeed-2mic-cpu-master

A device-tree overlay workaround that gets the **ReSpeaker 2-Mics Pi HAT v1.0** (WM8960 codec)
working on **Raspberry Pi OS (Trixie) with the 6.18-series Raspberry Pi kernels** — where the
official Seeed overlay currently deadlocks playback/capture.

- ✅ No DKMS, no out-of-tree kernel modules — plain device-tree only
- ✅ Uses the in-kernel `simple-audio-card` machine driver and the in-tree `snd_soc_wm8960` codec
- ✅ One line in `/boot/firmware/config.txt` to install, one line to roll back

---

## 🩹 Symptom — what the failure looks like

- The card **registers fine**: `aplay -l` lists `seeed2micvoicec`, and the codec probes on I2C
  (`dmesg` shows `wm8960 1-001a` successfully bound).
- But playback **hangs immediately**:

  ```
  $ aplay -D "plughw:1,0" test.wav
  Playing WAVE 'test.wav' : Signed 16 bit Little Endian, Rate 16000 Hz, Mono
  ^C Aborted by signal Interrupt...
  aplay: pcm_write:2178: write error: Interrupted system call
  ```

  No progress meter, no sound — the first `pcm_write` blocks forever. Capture has the same
  fate.
- `dmesg` tells the story:

  ```
  bcm2835-i2s fe203000.i2s: FIFO clear timed out: no PCM clock
  (clock consumer with the provider not running?)
  ```

- On the legacy DKMS driver path (`seeed-voicecard`), the same root cause surfaces as:

  ```
  wm8960 1-001a: No MCLK configured
  wm8960 1-001a: ASoC error (-22): at snd_soc_dai_hw_params()
  ```

## 🔍 Root cause — why the kernel never provides the clock

The official Seeed overlay (`respeaker-2mic-v1_0`) declares the **WM8960 codec as the PCM clock
master**:

```dts
simple-audio-card,bitclock-master = <&sound_master>;  /* sound_master = the codec */
simple-audio-card,frame-master  = <&sound_master>;
simple-audio-card,cpu { sound-dai = <&i2s_clk_consumer>; };
```

That is: the codec is supposed to **drive BCLK/LRCLK** on the I2S link, while the Raspberry Pi
(`bcm2835-i2s`, bound to the downstream `i2s_clk_consumer` node) runs as the clock *consumer*.

On the 6.18-series RPi kernels this provider link never comes up: the codec never starts the PCM
clocks, so the I2S controller's FIFO reset cannot be clocked, times out — and players sit in the
first write call indefinitely. The codec, the card registration and the I2C probing all work; it
is purely the clock handshake that is broken on this kernel generation.

Tracked upstream:

- [HinTak/seeed-voicecard#44 — “No MCLK on Raspberry Pi 5 kernel 6.18”](https://github.com/HinTak/seeed-voicecard/issues/44)
- [HinTak/seeed-voicecard#41 — “Kernel Version 6.18”](https://github.com/HinTak/seeed-voicecard/issues/41)
- [Seeed-Studio/seeed-linux-dtoverlays#152 — “Support on Kernel Version 6.18.x 32bit and 64bit”](https://github.com/Seeed-Studio/seeed-linux-dtoverlays/issues/152)

## 💡 The fix — the Pi provides the clock

This overlay **flips the clock roles**: the Raspberry Pi's I2S controller supplies BCLK/LRCLK,
and the WM8960 follows as slave. No change to wiring, routing or mixer topology.

| Aspect | Official Seeed overlay | This overlay |
|---|---|---|
| BCLK/LRCLK master | WM8960 codec | **Pi CPU DAI** (`&i2s`; no `bitclock-master` override) |
| I2S target node | `i2s_clk_consumer` | `&i2s` |
| codec `mclk` wiring | `clocks = <&wm8960_mclk>` (24 MHz) | `clocks = <&wm8960_mclk>` + `clock-names = "mclk"` → satisfies the 6.18 *“No MCLK configured”* check |
| divider math | implicit | `simple-audio-card,mclk-fs = <256>` → kernel derives SYSCLK/BCLK/LRCLK ratios |
| shared LRCLK hardware fact | `wlf,shared-lrclk` | kept (v1.0 ties ADC/DAC to one LRCLK line) |
| kernel modules | none (simple-card path) | none — `simple-audio-card` + in-tree `snd_soc_wm8960` |

Because the Pi drives the link whenever a stream runs, the *“provider not running”* deadlock
cannot occur by construction.

## 🛠️ Install

```bash
git clone <this-repo-url> && cd seeed-2mic-cpu-master
sudo ./install.sh
```

The script will:

1. install `device-tree-compiler` if missing,
2. compile `seeed-2mic-cpu-master-overlay.dts` → `.dtbo` and copy it to `/boot/firmware/overlays/`,
3. back up `/boot/firmware/config.txt` (timestamped `.bak`),
4. **comment out** known-conflicting leftovers (`dtoverlay=respeaker-2mic-v1_0`, `dtoverlay=i2s-mmap`, `dtoverlay=nospi10`),
5. append `dtoverlay=seeed-2mic-cpu-master` if not present,
6. ask before rebooting.

### Manual install (if you prefer)

```bash
sudo apt-get install -y device-tree-compiler
dtc -@ -I dts -O dtb -o /tmp/seeed-2mic-cpu-master.dtbo seeed-2mic-cpu-master-overlay.dts
sudo cp /tmp/seeed-2mic-cpu-master.dtbo /boot/firmware/overlays/
# in /boot/firmware/config.txt: replace/remove  dtoverlay=respeaker-2mic-v1_0  with:
echo "dtoverlay=seeed-2mic-cpu-master" | sudo tee -a /boot/firmware/config.txt
sudo reboot
```

## ✅ Verify

```bash
sudo ./verify.sh
```

or step by step:

```bash
# 1. card registered?
aplay -l | grep -i seeed2micvoicec

# 2. no clock errors since boot
sudo dmesg | grep -iE "fifo clear|no mclk|pcm clock" || echo "clean ✔"

# 3. loopback test (record 5 s, play it back through the HAT's 3.5mm jack)
arecord -D plughw:CARD=seeed2micvoicec -f S16_LE -r 16000 -d 5 -t wav /tmp/test.wav
aplay  -D plughw:CARD=seeed2micvoicec /tmp/test.wav
```

If playback runs but stays **silent**, the mixer is muted by default — unmute via
`alsamixer -c seeed2micvoicec` (F6/F4 for capture), especially `Playback`, `Headphone`,
`Left/Right Output Mixer PCM`, and the `Capture`/`Input Boost` path, then persist with
`sudo alsactl store`.

## ⚠️ Known calibration point

The physical oscillator frequency on this board generation is the one thing we could not verify
from software: Seeed's overlay declares **24 MHz**, the older (HinTak-era) overlay declared
**12.288 MHz**. This overlay ships with `12288000`. If audio plays back at the **wrong speed /
pitch**, edit the overlay (`clock-frequency = <24000000>;`), recompile, reinstall, reboot.

## ⏪ Rollback

```bash
# restore the backup written by install.sh, or by hand:
sudo sed -i 's/^dtoverlay=seeed-2mic-cpu-master/# dtoverlay=seeed-2mic-cpu-master/' /boot/firmware/config.txt
sudo reboot
```

## 📌 Scope / notes

- Verified on: **Raspberry Pi 4**, Raspberry Pi OS Trixie 64-bit, kernel `6.18.65+rpt-rpi-v8`,
  ReSpeaker 2-Mics Pi HAT **v1.0** (WM8960 @ I2C `0x1a`).
- For boards other than v1.0 (e.g. the v2.0 with the TI TLV320AIC3104 codec) see Seeed's matching
  overlays — this one is strictly for the v1.0 hardware.
- This is a **workaround** pending an upstream fix for the 6.18 rpi-kernel clock-provider path
  (see issue links above). Once Seeed's official overlay works again, switching back is the
  one-line rollback above.
