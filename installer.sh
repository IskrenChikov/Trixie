#!/bin/bash
#
# OpenAuto Patched Installer — Trixie / Raspberry Pi 4B edition
# Fork of: https://github.com/humeman/openauto-patched-installer
#
# Differences vs. the original installer:
#   - Uses openDsh/aasdk + openDsh/openauto (which support GStreamer video output).
#   - Drops the ilclient / OpenMAX IL build (legacy VideoCore stack, removed in
#     Bookworm and absent from 64-bit / Pi 4B).
#   - Patches aasdk SSLWrapper for OpenSSL 3 (set_FIPS_mode was removed).
#   - Patches openauto GStreamer pipeline to use v4l2h264dec (Pi 4 hardware
#     H.264 decoder) instead of avdec_h264 (software).
#   - Renames libusb-1.0.0-dev → libusb-1.0-0-dev and adds Qt5/GStreamer dev
#     packages required by the newer build path.
#   - Builds with GST_BUILD=TRUE (NOT RPI3_BUILD) so the OMX path is bypassed.
#
# Tested target: Raspberry Pi OS 13 (Trixie), 64-bit, Pi 4 Model B.
#
# Version: 1.0

set -o pipefail

# ----- helpers --------------------------------------------------------------

log () {
    echo -e "\e[1m\e[33m[OAInstaller]\e[0m \e[97m$1\e[0m"
}

warn () {
    echo -e "\e[1m\e[33m[OAInstaller]\e[0m \e[1m\e[33mWARNING:\e[0m \e[97m$1\e[0m"
}

die () {
    echo -e "\e[1m\e[31m[OAInstaller] ERROR:\e[0m \e[97m$1\e[0m" >&2
    echo -e "\e[31mReport at https://github.com/humeman/openauto-patched-installer/issues\e[0m" >&2
    exit 1
}

run () {
    "$@" || die "Command failed: $*"
}

ask () {
    # ask "Question?" → returns 0 for yes, 1 for no
    local reply
    while true; do
        echo -en "\e[1m\e[33m[OAInstaller]\e[0m \e[97m$1 [y/n] \e[0m"
        read -r reply
        case "${reply,,}" in
            y|yes) return 0 ;;
            n|no)  return 1 ;;
            *)     log "Please answer y or n." ;;
        esac
    done
}

check_dir () {
    # check_dir <path> <pretty-name> → returns 0 if dir is ready for fresh build
    if [ -d "$1" ]; then
        log "Directory $1 already exists."
        if ask "Wipe it and start fresh? (recommended)"; then
            run sudo rm -rf "$1"
            return 0
        else
            log "Keeping existing $2 directory."
            return 1
        fi
    fi
    return 0
}

# ----- preflight ------------------------------------------------------------

if [ "$(id -u)" -eq 0 ]; then
    die "Don't run this as root. The script will use sudo where it needs to."
fi

# Confirm OS / model. We don't hard-fail on mismatch; we warn so the user
# can proceed at their own risk on similar systems.
if [ -r /etc/os-release ]; then
    . /etc/os-release
    log "Detected OS: ${PRETTY_NAME:-unknown}"
    case "${VERSION_CODENAME:-}" in
        trixie) ;;
        bookworm) warn "Bookworm detected — script targets Trixie but most fixes still apply." ;;
        *)        warn "Untested OS codename '${VERSION_CODENAME:-?}'. Proceeding anyway." ;;
    esac
fi

if [ -r /proc/device-tree/model ]; then
    PI_MODEL="$(tr -d '\0' < /proc/device-tree/model)"
    log "Detected hardware: $PI_MODEL"
    case "$PI_MODEL" in
        *"Raspberry Pi 4"*) ;;
        *"Raspberry Pi 5"*) warn "Pi 5 detected — H.264 decoder differs (rpivid). Script targets Pi 4." ;;
        *"Raspberry Pi"*)   warn "Non-Pi-4 Raspberry Pi detected. Build may still work but is untested." ;;
        *)                  warn "Non-Pi hardware detected. Build may still work but is untested." ;;
    esac
fi

if ! ask "Continue with installation?"; then
    log "Aborted by user."
    exit 0
fi

# ----- apt update + dependencies -------------------------------------------

log "Updating APT index"
run sudo apt-get update

log "Installing build tools and runtime dependencies"
# Notes on packages:
#   - libusb-1.0.0-dev was renamed to libusb-1.0-0-dev in Debian.
#   - qtbase5-dev replaces the long-gone qt5-default.
#   - GStreamer plugins-good provides v4l2h264dec on Pi 4.
#   - libtag1-dev / libblkid-dev are needed by openauto sources.
#   - libraspberrypi-dev is kept ONLY for headers; we don't build ilclient.
run sudo apt-get install -y \
    build-essential cmake git pkg-config \
    libboost-all-dev \
    libusb-1.0-0-dev \
    libssl-dev \
    libprotobuf-dev protobuf-c-compiler protobuf-compiler \
    qtbase5-dev qttools5-dev qttools5-dev-tools \
    libqt5multimedia5 libqt5multimedia5-plugins libqt5multimediawidgets5 qtmultimedia5-dev \
    libqt5bluetooth5 qtconnectivity5-dev \
    pulseaudio librtaudio-dev \
    libtag1-dev libblkid-dev \
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
    gstreamer1.0-tools gstreamer1.0-plugins-base \
    gstreamer1.0-plugins-good gstreamer1.0-plugins-bad \
    gstreamer1.0-plugins-ugly gstreamer1.0-libav gstreamer1.0-alsa

if ask "Install Raspberry Pi headers (libraspberrypi-dev)? Recommended."; then
    # On Bookworm/Trixie these no longer ship ilclient sources, but the headers
    # are still useful for some build paths and harmless to install.
    run sudo apt-get install -y libraspberrypi-doc libraspberrypi-dev || \
        warn "Could not install libraspberrypi-*. Continuing — it's optional on Pi 4."
fi

# ----- check available swap (Pi 4 with 1-2 GB needs it for the build) -----

SWAP_MB=$(free -m | awk '/^Swap:/ {print $2}')
RAM_MB=$(free -m  | awk '/^Mem:/  {print $2}')
log "RAM: ${RAM_MB} MB, swap: ${SWAP_MB} MB"
if [ "$RAM_MB" -lt 3000 ] && [ "$SWAP_MB" -lt 1024 ]; then
    warn "Low RAM and little swap. Boost/Qt compilation may OOM with -j$(nproc)."
    warn "Consider: sudo dphys-swapfile swapoff && sudo sed -i 's/^CONF_SWAPSIZE.*/CONF_SWAPSIZE=2048/' /etc/dphys-swapfile && sudo dphys-swapfile setup && sudo dphys-swapfile swapon"
fi

# Pick parallelism based on RAM. Linker for openauto can use ~1.5 GB per job.
if [ "$RAM_MB" -ge 6000 ]; then JOBS=$(nproc)
elif [ "$RAM_MB" -ge 3000 ]; then JOBS=$(( $(nproc) > 3 ? 3 : $(nproc) ))
else                                JOBS=2
fi
log "Using -j${JOBS} for compilation."

# ----- aasdk ---------------------------------------------------------------

cd "$HOME" || die "Cannot cd to $HOME"
log "Cloning aasdk (openDsh fork — has newer fixes than icecube45/f1xpl)"
if check_dir "$HOME/aasdk" aasdk; then
    run git clone --depth=1 -b master https://github.com/openDsh/aasdk aasdk
fi

log "Patching aasdk for OpenSSL 3 (FIPS_mode_set / set_FIPS_mode removed in 3.x)"
SSLW="$HOME/aasdk/src/Transport/SSLWrapper.cpp"
if [ -f "$SSLW" ]; then
    # Two cases to handle:
    #   1. `return FIPS_mode_set(mode);`  → must keep a return value, so replace
    #      with `return 1;` (OpenSSL 3 has no FIPS in the default provider; the
    #      old API always returned 1 on success and aasdk only checks for non-0).
    #   2. Bare statements like `set_FIPS_mode(0);` in destructors → just
    #      comment out.
    # Both sed expressions are idempotent: they only match lines that aren't
    # already commented out.
    if grep -Eq 'FIPS_mode|set_FIPS_mode' "$SSLW" \
        && ! grep -Eq 'OAInstaller: removed for OpenSSL 3' "$SSLW"; then
        # Case 1: return statement → must keep a return value
        sed -i -E 's#^([[:space:]]*)return[[:space:]]+(FIPS_mode_set|set_FIPS_mode)[^;]*;#\1return 1; // OAInstaller: removed for OpenSSL 3#g' "$SSLW"
        # Case 2: bare statement → comment out. Idempotency guaranteed by the
        # outer grep guard, so no need for clever non-comment anchors.
        sed -i -E 's#^([[:space:]]*)((FIPS_mode_set|set_FIPS_mode)[^;]*;.*)#\1// \2 // OAInstaller: removed for OpenSSL 3#g' "$SSLW"
        log "  SSLWrapper.cpp patched."
    else
        log "  SSLWrapper.cpp already clean or already patched."
    fi
else
    warn "SSLWrapper.cpp not found at expected path; the upstream fork may have moved it."
fi

log "Building aasdk"
if check_dir "$HOME/aasdk_build" aasdk_build; then
    run mkdir -p "$HOME/aasdk_build"
fi
cd "$HOME/aasdk_build" || die "Cannot cd to aasdk_build"
run cmake -DCMAKE_BUILD_TYPE=Release "$HOME/aasdk"
run make "-j${JOBS}"

# ----- openauto ------------------------------------------------------------

cd "$HOME" || die "Cannot cd to $HOME"
log "Cloning openauto (openDsh fork — supports GStreamer video output)"
if check_dir "$HOME/openauto" openauto; then
    run git clone --depth=1 -b develop https://github.com/openDsh/openauto openauto
fi

log "Patching openauto GStreamer pipeline for Pi 4 hardware H.264 decoder"
GSTVO="$HOME/openauto/openauto/Projection/GSTVideoOutput.cpp"
if [ -f "$GSTVO" ]; then
    # avdec_h264 is software-only and tanks performance on Pi 4. v4l2h264dec
    # uses the Pi's hardware decoder via V4L2 m2m. This sed is idempotent.
    if grep -q 'avdec_h264' "$GSTVO"; then
        sed -i 's/avdec_h264/v4l2h264dec/g' "$GSTVO"
        log "  GSTVideoOutput.cpp now uses v4l2h264dec."
    else
        log "  GSTVideoOutput.cpp already uses a non-avdec decoder — leaving as-is."
    fi
else
    warn "GSTVideoOutput.cpp not found; openauto layout may have changed upstream."
fi

# Some older revisions of aasdk_proto have a 'optional' field in proto3 that
# protoc 3.21+ on Trixie rejects without --experimental_allow_proto3_optional.
# Inject the flag into the proto build command if needed.
PROTO_CMAKE="$HOME/aasdk/aasdk_proto/CMakeLists.txt"
if [ -f "$PROTO_CMAKE" ] && grep -q "PROTOBUF_GENERATE_CPP" "$PROTO_CMAKE"; then
    : # generate_cpp is fine, nothing to patch here on current openDsh master
fi

log "Building openauto"
if check_dir "$HOME/openauto_build" openauto_build; then
    run mkdir -p "$HOME/openauto_build"
fi
cd "$HOME/openauto_build" || die "Cannot cd to openauto_build"

# IMPORTANT: do NOT pass -DRPI3_BUILD=TRUE — that activates the OMX video path
# which is broken on Pi 4B / KMS / 64-bit. -DGST_BUILD=TRUE picks the
# GStreamer-based projection that uses the v4l2h264dec we patched in above.
run cmake \
    -DCMAKE_BUILD_TYPE=Release \
    -DGST_BUILD=TRUE \
    -DAASDK_INCLUDE_DIRS="$HOME/aasdk/include" \
    -DAASDK_LIBRARIES="$HOME/aasdk_build/libaasdk.so" \
    -DAASDK_PROTO_INCLUDE_DIRS="$HOME/aasdk_build" \
    -DAASDK_PROTO_LIBRARIES="$HOME/aasdk_build/libaasdk_proto.so" \
    "$HOME/openauto"

run make "-j${JOBS}"

# ----- udev rule + optional systemd service --------------------------------

log "Installing udev rule so OpenAuto can talk to phones without sudo"
sudo tee /etc/udev/rules.d/51-android-auto.rules >/dev/null <<'EOF'
# Android devices in Android Auto / accessory mode
SUBSYSTEM=="usb", ATTR{idVendor}=="18d1", MODE="0660", GROUP="plugdev"
SUBSYSTEM=="usb", ATTR{idVendor}=="04e8", MODE="0660", GROUP="plugdev"
SUBSYSTEM=="usb", ATTR{idVendor}=="22b8", MODE="0660", GROUP="plugdev"
SUBSYSTEM=="usb", ATTR{idVendor}=="2717", MODE="0660", GROUP="plugdev"
SUBSYSTEM=="usb", ATTR{idVendor}=="12d1", MODE="0660", GROUP="plugdev"
EOF
run sudo udevadm control --reload-rules
run sudo udevadm trigger
run sudo usermod -aG plugdev "$USER"

if ask "Install a systemd user service to autostart OpenAuto on login?"; then
    mkdir -p "$HOME/.config/systemd/user"
    cat > "$HOME/.config/systemd/user/openauto.service" <<EOF
[Unit]
Description=OpenAuto (Android Auto head unit)
After=graphical-session.target

[Service]
Type=simple
ExecStart=$HOME/openauto_build/autoapp
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
    systemctl --user daemon-reload || true
    log "Service installed. Enable with: systemctl --user enable --now openauto.service"
fi

# ----- config.txt sanity check ---------------------------------------------

CONFIG_TXT=/boot/firmware/config.txt
[ -f "$CONFIG_TXT" ] || CONFIG_TXT=/boot/config.txt
if [ -f "$CONFIG_TXT" ]; then
    if ! grep -q '^dtoverlay=vc4-kms-v3d' "$CONFIG_TXT"; then
        warn "vc4-kms-v3d overlay not enabled in $CONFIG_TXT. Hardware video"
        warn "decoding via v4l2h264dec needs the KMS driver. On a default Trixie"
        warn "image this is on by default — check raspi-config → Advanced → GL Driver."
    fi
fi

# ----- done ----------------------------------------------------------------

log "Done!"
log "Binary: \e[1m$HOME/openauto_build/autoapp\e[0m"
log "Run with: \e[1m$HOME/openauto_build/autoapp\e[0m  (no sudo needed thanks to the udev rule — log out/in once first)"
log ""
log "If video is black/laggy, run the binary from a terminal and watch for"
log "GStreamer errors. The most common ones on Trixie + Pi 4:"
log "  - 'no element v4l2h264dec'  → install gstreamer1.0-plugins-good"
log "  - 'Could not open DRM module' → you're under X11; switch to console or Wayland"
log ""
if ask "Launch OpenAuto now?"; then
    "$HOME/openauto_build/autoapp"
fi

log "Enjoy. — patched for Trixie + Pi 4B"
