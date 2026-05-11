# OpenAuto Patched Installer — Trixie + Pi 4B fork

Patched version of [humeman/openauto-patched-installer](https://github.com/humeman/openauto-patched-installer)
that actually compiles and runs on **Raspberry Pi OS 13 (Trixie)** on a
**Raspberry Pi 4 Model B**.

The original installer was last tested on Raspbian Buster (2019) and breaks in
several ways on Trixie. This fork fixes those breakages.

## What changed vs. the original

| Problem in original | Fix here |
|---|---|
| `icecube45/aasdk` calls `set_FIPS_mode(0)` — removed in OpenSSL 3 (Trixie ships OpenSSL 3.x). | Switch to `openDsh/aasdk`; sed-patch the call out at install time. |
| Builds `ilclient` from `/opt/vc/src/hello_pi/libs/ilclient` — that path is gone in Bookworm/Trixie. | Drop the ilclient step entirely. OMX is dead on 64-bit / KMS anyway. |
| `humeman/openauto` uses OpenMAX IL for video — unsupported on Pi 4 with the KMS driver. | Switch to `openDsh/openauto` and build with `-DGST_BUILD=TRUE` (GStreamer path). |
| Package `libusb-1.0.0-dev` no longer exists. | Use `libusb-1.0-0-dev` (current Debian name). |
| Package `qt5-default` was dropped in Bullseye. | Use `qtbase5-dev`. |
| Default GStreamer pipeline uses `avdec_h264` (software decode → laggy 1080p). | Patch `GSTVideoOutput.cpp` to use `v4l2h264dec` (Pi 4 hardware decoder). |
| `RPI3_BUILD=TRUE` flag pulls in the OMX path that won't link. | Don't pass it; use `GST_BUILD=TRUE` instead. |
| Script needed `sudo` to run OpenAuto. | Adds a udev rule so the `plugdev` group can access AOA-mode phones. |
| No autostart. | Optional systemd user service `openauto.service`. |

## Installation

```bash
sudo apt update
sudo apt install -y git
cd ~
git clone https://github.com/humeman/openauto-patched-installer
chmod +x openauto-patched-installer/installer.sh
openauto-patched-installer/installer.sh
```

Then log out and back in (so your user picks up the new `plugdev` group), plug
in your phone, and either run `~/openauto_build/autoapp` from a terminal or
`systemctl --user enable --now openauto.service` if you installed the service.

## Requirements

- Raspberry Pi 4 Model B (any RAM size; 1 GB needs extra swap — script will warn).
- Raspberry Pi OS 13 (Trixie), 64-bit recommended. Bookworm mostly works too;
  the script warns but proceeds.
- KMS driver enabled (`dtoverlay=vc4-kms-v3d` in `/boot/firmware/config.txt`).
  This is the default on Trixie; only edit if you've previously disabled it.
- Internet connection for `apt` and `git clone`.

## Troubleshooting

**Black screen / no video when phone connects.**
Run `~/openauto_build/autoapp` from a terminal and look at GStreamer errors.
The two common ones on Trixie + Pi 4:

- `no element "v4l2h264dec"` → `sudo apt install gstreamer1.0-plugins-good`.
- `Could not open DRM module` → you're running OpenAuto under X11 while
  something else holds the DRM master. Switch to a Wayland session or run from
  a virtual console (`Ctrl+Alt+F2`).

**Build runs out of memory on 1–2 GB Pi 4.**
Increase swap before running the installer:

```bash
sudo dphys-swapfile swapoff
sudo sed -i 's/^CONF_SWAPSIZE.*/CONF_SWAPSIZE=2048/' /etc/dphys-swapfile
sudo dphys-swapfile setup
sudo dphys-swapfile swapon
```

The installer detects low memory and prints the same advice.

**Phone not detected.**
- Check that you logged out and back in after install (the udev rule needs the
  new `plugdev` group membership to take effect).
- Verify the phone shows up: `lsusb` should list it.
- Some manufacturers use vendor IDs not in the udev rule. Add yours to
  `/etc/udev/rules.d/51-android-auto.rules` and run
  `sudo udevadm control --reload-rules && sudo udevadm trigger`.

## Honest disclaimer

OpenAuto upstream (`f1xpl/openauto`) is unmaintained and the forks I'm using
(`openDsh/openauto`, `openDsh/aasdk`) haven't seen major commits in a while
either. This installer is a best-effort patch job. It compiles and runs on
Trixie + Pi 4B today, but newer Android Auto protocol changes from Google can
break it at any time without warning. If the build fails on a future Trixie
point release, the patches in `installer.sh` are easy to read and adjust.

If you have a build issue specific to Trixie or Pi 4B, open an issue with the
full output and your `lsb_release -a` and `uname -a`.

## Credits

- **aasdk** (current build): [openDsh/aasdk](https://github.com/openDsh/aasdk),
  forked from `rsjudka` ← `f1xpl/aasdk`.
- **openauto** (current build): [openDsh/openauto](https://github.com/openDsh/openauto),
  forked from `opencardev` ← `f1xpl/openauto`.
- **Original installer**: [humeman/openauto-patched-installer](https://github.com/humeman/openauto-patched-installer).
