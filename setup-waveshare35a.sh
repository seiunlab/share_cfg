#!/usr/bin/env bash
# ==============================================================================
# Waveshare 3.5inch RPi LCD (A) — All-in-One Automated Setup Script
# Reference: https://www.waveshare.com/wiki/3.5inch_RPi_LCD_(A)
#
# Supports:
#   - Raspberry Pi OS Trixie & Bookworm (Desktop: Pi 4 / Pi 5)
#   - Raspberry Pi OS Trixie & Bookworm (Lite: All Raspberry Pi versions)
#   - Raspberry Pi OS Bullseye 64-bit (FBCP build + rc.local)
#   - Raspberry Pi OS Bullseye 32-bit & Buster (waveshare/LCD-show)
#   - Touch calibration (evdev + xinput-calibrator + 99-calibration.conf)
#   - Screen rotation (0 / 90 / 180 / 270 degrees with synced touch matrix)
#   - Optional Camera coexistence mode (vc4-kms-v3d + 98-spi-screen.conf)
#   - Optional Virtual Keyboard (matchbox-keyboard + toggle script + panel icon)
#   - Safe backup & full --uninstall restoration
# ==============================================================================

set -euo pipefail

SCRIPT_VERSION="1.0.0"
MARKER_BEGIN="# >>> waveshare35a-auto-setup >>>"
MARKER_END="# <<< waveshare35a-auto-setup <<<"
DISABLED_TAG="# [waveshare35a-disabled] "
BACKUP_BASE="/var/backups/waveshare35a-setup"
WAVESHARE_DTBO_URL="https://files.waveshare.com/wiki/common/Waveshare35a.zip"
WAVESHARE_FBCP_URL="https://files.waveshare.com/wiki/common/Rpi-fbcp.zip"
WAVESHARE_LCDSHOW_REPO="https://github.com/waveshare/LCD-show.git"

# Default CLI options
MODE="auto"
ROTATE="0"
ENABLE_CAMERA=0
ENABLE_KEYBOARD=0
INSTALL_BROWSER=0
SKIP_UPGRADE=0
NO_REBOOT=0
DO_UNINSTALL=0
DO_FIX_ADS7846=0
DRY_RUN=0
TARGET_USER=""

# ------------------------------------------------------------------------------
# Logging Helpers
# ------------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { echo -e "${CYAN}[INFO]${NC} $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_err()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }

usage() {
    cat <<'EOF'
Waveshare 3.5inch RPi LCD (A) Automated Setup Script

Usage:
  sudo bash setup-waveshare35a.sh [OPTIONS]

  # One-liner from GitHub:
  curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash
  curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash -s -- --rotate 180 --keyboard

Options:
  --mode <mode>       Setup mode (default: auto)
                        auto             Auto-detect OS, arch, Pi model, and Desktop/Lite
                        bookworm-desktop Trixie/Bookworm Desktop (Wiki 3.1.1: Pi 4 & Pi 5)
                        bookworm-lite    Trixie/Bookworm Lite    (Wiki 3.1.2: All Pi models)
                        bullseye-64      Bullseye 64-bit FBCP    (Wiki 3.2)
                        legacy-lcdshow   Bullseye 32-bit/Buster  (Wiki 3.3: LCD-show)
  --rotate <deg>      Screen orientation: 0, 90, 180, or 270 (default: 0)
  --camera            Enable camera coexistence config on Bookworm/Trixie (Wiki 3.1.1 Step 5)
  --keyboard          Install & configure matchbox-keyboard virtual keyboard (Wiki 3.5)
  --with-browser      Install Chromium browser in bookworm-lite mode (Wiki 3.1.2 optional)
  --user <username>   Target login user for .bash_profile / autologin (default: auto-detected)
  --skip-upgrade      Skip 'apt upgrade / full-upgrade' in bookworm-lite mode (faster setup)
  --no-reboot         Do not automatically reboot after setup completes
  --fix-ads7846       Remove dtoverlay=ads7846 from config.txt (Wiki 3.3.1 apt-upgrade fix)
  --uninstall         Restore backed-up config files and remove waveshare35a settings
  --dry-run           Show detected environment and planned actions without modifying files
  -h, --help          Show this help message
EOF
}

# ------------------------------------------------------------------------------
# Argument Parsing
# ------------------------------------------------------------------------------
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --mode)
                [[ $# -lt 2 ]] && { log_err "--mode requires an argument."; exit 1; }
                MODE="$2"; shift 2 ;;
            --rotate)
                [[ $# -lt 2 ]] && { log_err "--rotate requires an argument."; exit 1; }
                ROTATE="$2"; shift 2 ;;
            --user)
                [[ $# -lt 2 ]] && { log_err "--user requires an argument."; exit 1; }
                TARGET_USER="$2"; shift 2 ;;
            --camera)       ENABLE_CAMERA=1; shift ;;
            --keyboard)     ENABLE_KEYBOARD=1; shift ;;
            --with-browser) INSTALL_BROWSER=1; shift ;;
            --skip-upgrade) SKIP_UPGRADE=1; shift ;;
            --no-reboot)    NO_REBOOT=1; shift ;;
            --fix-ads7846)  DO_FIX_ADS7846=1; shift ;;
            --uninstall)    DO_UNINSTALL=1; shift ;;
            --dry-run)      DRY_RUN=1; shift ;;
            -h|--help)      usage; exit 0 ;;
            *)
                log_err "Unknown option: $1"
                usage
                exit 1 ;;
        esac
    done

    case "$MODE" in
        auto|bookworm-desktop|bookworm-lite|bullseye-64|legacy-lcdshow) ;;
        *) log_err "Invalid --mode: $MODE"; exit 1 ;;
    esac

    case "$ROTATE" in
        0|90|180|270) ;;
        *) log_err "Invalid --rotate: $ROTATE (must be 0, 90, 180, or 270)"; exit 1 ;;
    esac
}

# ------------------------------------------------------------------------------
# Environment Detection
# ------------------------------------------------------------------------------
detect_environment() {
    OS_CODENAME="unknown"
    OS_PRETTY="unknown"
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        source /etc/os-release
        OS_CODENAME="${VERSION_CODENAME:-unknown}"
        OS_PRETTY="${PRETTY_NAME:-unknown}"
    fi

    ARCH="$(dpkg --print-architecture 2>/dev/null || uname -m)"

    PI_MODEL="Unknown"
    if [[ -r /proc/device-tree/model ]]; then
        PI_MODEL="$(tr -d '\0' < /proc/device-tree/model)"
    fi

    # Determine boot & config.txt paths
    if [[ -f /boot/firmware/config.txt ]]; then
        BOOT_DIR="/boot/firmware"
    elif [[ -f /boot/config.txt ]]; then
        BOOT_DIR="/boot"
    else
        BOOT_DIR="/boot/firmware"
        log_warn "config.txt not found in /boot/firmware or /boot; defaulting to $BOOT_DIR"
    fi
    CONFIG_TXT="${BOOT_DIR}/config.txt"

    # Determine overlays directories (copy to all valid locations)
    OVERLAY_DIRS=()
    [[ -d /boot/firmware/overlays ]] && OVERLAY_DIRS+=("/boot/firmware/overlays")
    if [[ -d /boot/overlays ]]; then
        if [[ ! -d /boot/firmware/overlays ]] || [[ "$(readlink -f /boot/overlays)" != "$(readlink -f /boot/firmware/overlays)" ]]; then
            OVERLAY_DIRS+=("/boot/overlays")
        fi
    fi
    if [[ ${#OVERLAY_DIRS[@]} -eq 0 ]]; then
        OVERLAY_DIRS+=("${BOOT_DIR}/overlays")
    fi

    # Detect Desktop vs Lite
    IS_DESKTOP=0
    if dpkg -l raspberrypi-ui-mods 2>/dev/null | grep -q '^ii' || \
       dpkg -l lxsession 2>/dev/null | grep -q '^ii' || \
       dpkg -l labwc 2>/dev/null | grep -q '^ii' || \
       dpkg -l wayfire 2>/dev/null | grep -q '^ii' || \
       command -v startx >/dev/null 2>&1; then
        IS_DESKTOP=1
    fi

    # Determine target non-root user
    if [[ -z "$TARGET_USER" ]]; then
        if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
            TARGET_USER="${SUDO_USER}"
        elif id -u pi >/dev/null 2>&1; then
            TARGET_USER="pi"
        else
            TARGET_USER="$(awk -F: '$3 >= 1000 && $3 < 65534 {print $1; exit}' /etc/passwd || true)"
        fi
    fi

    if [[ -n "$TARGET_USER" ]] && id -u "$TARGET_USER" >/dev/null 2>&1; then
        TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
    else
        TARGET_USER="root"
        TARGET_HOME="/root"
        log_warn "No non-root user detected; falling back to root."
    fi

    # Resolve --mode auto
    RESOLVED_MODE="$MODE"
    if [[ "$MODE" == "auto" ]]; then
        case "$OS_CODENAME" in
            trixie|bookworm)
                if [[ $IS_DESKTOP -eq 1 ]] && [[ "$PI_MODEL" =~ Raspberry\ Pi\ (4|5|Compute\ Module\ (4|5)) ]]; then
                    RESOLVED_MODE="bookworm-desktop"
                elif [[ $IS_DESKTOP -eq 0 ]]; then
                    RESOLVED_MODE="bookworm-lite"
                else
                    # Non-Pi4/5 running Bookworm/Trixie Desktop: Wiki 3.1.2 approach without reinstalling full desktop
                    RESOLVED_MODE="bookworm-desktop"
                fi
                ;;
            bullseye)
                if [[ "$ARCH" == "arm64" || "$ARCH" == "aarch64" ]]; then
                    RESOLVED_MODE="bullseye-64"
                else
                    RESOLVED_MODE="legacy-lcdshow"
                fi
                ;;
            buster|stretch)
                RESOLVED_MODE="legacy-lcdshow"
                ;;
            *)
                log_warn "Unrecognized OS codename '${OS_CODENAME}'. Defaulting to bookworm-desktop."
                RESOLVED_MODE="bookworm-desktop"
                ;;
        esac
    fi
}

print_summary() {
    echo "======================================================================"
    echo " Waveshare 3.5inch RPi LCD (A) Automated Setup (v${SCRIPT_VERSION})"
    echo "======================================================================"
    echo " OS             : ${OS_PRETTY} (${OS_CODENAME})"
    echo " Architecture   : ${ARCH}"
    echo " Pi Model       : ${PI_MODEL}"
    echo " Desktop Found  : $([[ $IS_DESKTOP -eq 1 ]] && echo 'Yes' || echo 'No (Lite)')"
    echo " Boot Config    : ${CONFIG_TXT}"
    echo " Overlay Dir(s) : ${OVERLAY_DIRS[*]}"
    echo " Target User    : ${TARGET_USER} (${TARGET_HOME})"
    echo " Selected Mode  : ${RESOLVED_MODE}"
    echo " Rotation       : ${ROTATE} deg"
    echo " Camera Mode    : $([[ $ENABLE_CAMERA -eq 1 ]] && echo 'Enabled' || echo 'Disabled')"
    echo " Virtual Kbd    : $([[ $ENABLE_KEYBOARD -eq 1 ]] && echo 'Enabled' || echo 'Disabled')"
    echo "======================================================================"
}

# ------------------------------------------------------------------------------
# Backup & File Manipulation Helpers
# ------------------------------------------------------------------------------
init_backup_dir() {
    BACKUP_DIR="${BACKUP_BASE}/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$BACKUP_DIR"
    ln -sfn "$BACKUP_DIR" "${BACKUP_BASE}/latest"
    log_info "Backup directory created: ${BACKUP_DIR}"
}

backup_file() {
    local src="$1"
    if [[ -f "$src" ]]; then
        local dst="${BACKUP_DIR}${src}"
        if [[ ! -f "$dst" ]]; then
            mkdir -p "$(dirname "$dst")"
            cp -a "$src" "$dst"
        fi
    fi
}

strip_managed_block() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    local tmp
    tmp="$(mktemp)"
    awk -v start="$MARKER_BEGIN" -v end="$MARKER_END" '
        $0 == start { skip=1; next }
        $0 == end   { skip=0; next }
        !skip       { print }
    ' "$file" > "$tmp"
    cat "$tmp" > "$file"
    rm -f "$tmp"
}

comment_out_config_pattern() {
    local file="$1"
    local regex="$2"
    [[ -f "$file" ]] || return 0
    local tmp
    tmp="$(mktemp)"
    awk -v re="$regex" -v tag="$DISABLED_TAG" '
        $0 ~ re && $0 !~ /^[[:space:]]*#/ { print tag $0; next }
        { print }
    ' "$file" > "$tmp"
    cat "$tmp" > "$file"
    rm -f "$tmp"
}

restore_commented_config_lines() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    local tmp
    tmp="$(mktemp)"
    awk -v tag="$DISABLED_TAG" '
        index($0, tag) == 1 { print substr($0, length(tag) + 1); next }
        { print }
    ' "$file" > "$tmp"
    cat "$tmp" > "$file"
    rm -f "$tmp"
}

# ------------------------------------------------------------------------------
# Rotation Mapping (Display Overlay + ADS7846 Touch Calibration)
# ------------------------------------------------------------------------------
get_overlay_line() {
    case "$ROTATE" in
        0)   echo "dtoverlay=waveshare35a" ;;
        90)  echo "dtoverlay=waveshare35a:rotate=180" ;;
        180) echo "dtoverlay=waveshare35a:rotate=270" ;;
        270) echo "dtoverlay=waveshare35a:rotate=0" ;;
    esac
}

get_touch_calibration() {
    # Returns "CALIB_STRING|SWAP_AXES"
    # Base (0 deg / landscape): Wiki exact values "3932 300 294 3801", SwapAxes=1
    case "$ROTATE" in
        0)   echo "3932 300 294 3801|1" ;;
        90)  echo "3932 300 3801 294|0" ;;
        180) echo "300 3932 3801 294|1" ;;
        270) echo "300 3932 294 3801|0" ;;
    esac
}

# ------------------------------------------------------------------------------
# Shared Installation Steps
# ------------------------------------------------------------------------------
install_waveshare35a_dtbo() {
    log_info "Installing waveshare35a.dtbo..."
    apt-get update -qq
    apt-get install -y unzip wget cmake

    local workdir
    workdir="$(mktemp -d)"
    trap 'rm -rf "$workdir"' RETURN

    wget -q --show-progress -O "${workdir}/Waveshare35a.zip" "$WAVESHARE_DTBO_URL"
    unzip -qo "${workdir}/Waveshare35a.zip" -d "$workdir"

    local dtbo_file
    dtbo_file="$(find "$workdir" -maxdepth 3 -name 'waveshare35a.dtbo' | head -n 1 || true)"
    if [[ -z "$dtbo_file" ]]; then
        log_err "waveshare35a.dtbo not found inside Waveshare35a.zip!"
        exit 1
    fi

    for dir in "${OVERLAY_DIRS[@]}"; do
        mkdir -p "$dir"
        cp -f "$dtbo_file" "${dir}/waveshare35a.dtbo"
        log_ok "Copied waveshare35a.dtbo -> ${dir}/"
    done
}

configure_boot_config() {
    local cvt_res="$1"       # e.g., "480 320" or "640 480"
    local include_mode1="$2" # 1 = include hdmi_mode=1 (Pi4/5 & Bullseye64), 0 = omit (Lite)
    local enable_kms="$3"    # 1 = keep/add vc4-kms-v3d (camera mode), 0 = disable vc4-kms-v3d

    log_info "Configuring ${CONFIG_TXT}..."
    backup_file "$CONFIG_TXT"
    strip_managed_block "$CONFIG_TXT"

    if [[ "$enable_kms" -eq 0 ]]; then
        # Block dtoverlay=vc4-kms-v3d and vc4-fkms-v3d (FBCP CLOSE.jpg in Wiki)
        comment_out_config_pattern "$CONFIG_TXT" '^[[:space:]]*dtoverlay=vc4-f?kms-v3d'
    else
        restore_commented_config_lines "$CONFIG_TXT"
    fi

    local overlay_line
    overlay_line="$(get_overlay_line)"

    {
        echo ""
        echo "$MARKER_BEGIN"
        echo "[all]"
        echo "dtparam=spi=on"
        echo "${overlay_line}"
        echo "hdmi_force_hotplug=1"
        echo "max_usb_current=1"
        echo "hdmi_group=2"
        if [[ "$include_mode1" -eq 1 ]]; then
            echo "hdmi_mode=1"
        fi
        echo "hdmi_mode=87"
        echo "hdmi_cvt ${cvt_res} 60 6 0 0 0"
        echo "hdmi_drive=2"
        echo "display_rotate=0"
        if [[ "$enable_kms" -eq 1 ]]; then
            echo "dtoverlay=vc4-kms-v3d"
            echo "max_framebuffers=2"
        fi
        echo "$MARKER_END"
    } >> "$CONFIG_TXT"

    log_ok "Updated ${CONFIG_TXT} (${overlay_line}, hdmi_cvt=${cvt_res}, camera=${enable_kms})"
}

configure_touchscreen() {
    log_info "Configuring resistive touchscreen (evdev + xinput-calibrator)..."
    apt-get update -qq
    apt-get install -y xserver-xorg-input-evdev xinput-calibrator

    mkdir -p /usr/share/X11/xorg.conf.d
    if [[ -f /usr/share/X11/xorg.conf.d/10-evdev.conf ]]; then
        cp -rf /usr/share/X11/xorg.conf.d/10-evdev.conf /usr/share/X11/xorg.conf.d/45-evdev.conf
    else
        log_warn "/usr/share/X11/xorg.conf.d/10-evdev.conf not found; evdev may use default rules."
    fi

    local calib_pair calib_vals swap_axes
    calib_pair="$(get_touch_calibration)"
    calib_vals="${calib_pair%%|*}"
    swap_axes="${calib_pair##*|}"

    local calib_conf="/usr/share/X11/xorg.conf.d/99-calibration.conf"
    backup_file "$calib_conf"
    cat > "$calib_conf" <<EOF
${MARKER_BEGIN}
Section "InputClass"
    Identifier "calibration"
    MatchProduct "ADS7846 Touchscreen"
    Option "Calibration" "${calib_vals}"
    Option "SwapAxes" "${swap_axes}"
    Option "EmulateThirdButton" "1"
    Option "EmulateThirdButtonTimeout" "1000"
    Option "EmulateThirdButtonMoveThreshold" "300"
EndSection
${MARKER_END}
EOF
    log_ok "Wrote ${calib_conf} (Calibration=\"${calib_vals}\", SwapAxes=\"${swap_axes}\")"
}

configure_bookworm_x11_autostart() {
    log_info "Configuring X11 auto-start for user '${TARGET_USER}'..."

    # 1. ~/.bash_profile (guarded so SSH logins never hang trying to run startx!)
    local bash_profile="${TARGET_HOME}/.bash_profile"
    touch "$bash_profile"
    backup_file "$bash_profile"
    strip_managed_block "$bash_profile"

    cat >> "$bash_profile" <<EOF

${MARKER_BEGIN}
# Auto-start Xorg on Waveshare 3.5" SPI LCD (only on local tty1; avoids SSH delay)
if [ -z "\${SSH_CONNECTION:-}" ] && [ -z "\${DISPLAY:-}" ] && [ "\$(tty 2>/dev/null)" = "/dev/tty1" ]; then
    if [ -e /dev/fb1 ]; then
        export FRAMEBUFFER=/dev/fb1
    else
        export FRAMEBUFFER=/dev/fb0
    fi
    startx 2> /tmp/xorg_errors
fi
${MARKER_END}
EOF
    chown "${TARGET_USER}:${TARGET_USER}" "$bash_profile"
    log_ok "Updated ${bash_profile}"

    # 2. /usr/share/X11/xorg.conf.d/99-fbturbo.~ (per Wiki)
    mkdir -p /usr/share/X11/xorg.conf.d
    local fbturbo_tilde="/usr/share/X11/xorg.conf.d/99-fbturbo.~"
    backup_file "$fbturbo_tilde"
    cat > "$fbturbo_tilde" <<EOF
${MARKER_BEGIN}
Section "Device"
    Identifier "Allwinner A10/A13 FBDEV"
    Driver "fbturbo"
    Option "fbdev" "/dev/fb0"
    Option "SwapbuffersWait" "true"
EndSection
${MARKER_END}
EOF

    # If an active 99-fbturbo.conf points to /dev/fb0, back it up and move aside
    if [[ -f /usr/share/X11/xorg.conf.d/99-fbturbo.conf ]]; then
        backup_file /usr/share/X11/xorg.conf.d/99-fbturbo.conf
        mv -f /usr/share/X11/xorg.conf.d/99-fbturbo.conf /usr/share/X11/xorg.conf.d/99-fbturbo.conf.bak
    fi

    # 3. Camera coexistence X11 fbdev config (Wiki 3.1.1 Step 5)
    if [[ $ENABLE_CAMERA -eq 1 ]]; then
        mkdir -p /etc/X11/xorg.conf.d
        local spi_conf="/etc/X11/xorg.conf.d/98-spi-screen.conf"
        backup_file "$spi_conf"
        cat > "$spi_conf" <<EOF
${MARKER_BEGIN}
Section "Device"
    Identifier "SPI Screen"
    Driver "fbdev"
    Option "fbdev" "/dev/fb0"
EndSection
${MARKER_END}
EOF
        log_ok "Wrote camera coexistence config: ${spi_conf}"
    fi

    # 4. CLI auto-login & switch Wayland -> X11 (raspi-config)
    if command -v raspi-config >/dev/null 2>&1; then
        log_info "Setting CLI auto-login (B2) and X11 backend (W1) via raspi-config..."
        raspi-config nonint do_boot_behaviour B2 || log_warn "raspi-config do_boot_behaviour B2 returned non-zero"
        raspi-config nonint do_wayland W1 2>/dev/null || log_warn "raspi-config do_wayland W1 not supported on this OS; continuing."
    else
        log_warn "raspi-config not found; skipping automated B2/W1 switch."
    fi

    # Ensure getty@tty1 autologin targets the detected user even if not 'pi'
    if [[ "$TARGET_USER" != "root" ]]; then
        local getty_dropin="/etc/systemd/system/getty@tty1.service.d/autologin.conf"
        if [[ -f "$getty_dropin" ]]; then
            backup_file "$getty_dropin"
            sed -i "s/--autologin [^ ]*/--autologin ${TARGET_USER}/g" "$getty_dropin"
            systemctl daemon-reload || true
            log_ok "Verified tty1 autologin user is '${TARGET_USER}'"
        fi
    fi
}

install_virtual_keyboard() {
    log_info "Installing virtual keyboard (matchbox-keyboard) [Wiki 3.5]..."
    apt-get update -qq
    apt-get install -y matchbox-keyboard

    local toggle_script="/usr/bin/toggle-matchbox-keyboard.sh"
    cat > "$toggle_script" <<'EOF'
#!/bin/bash
# Toggle matchbox-keyboard virtual keyboard
PID="$(pidof matchbox-keyboard || true)"
if [ -n "$PID" ]; then
    killall matchbox-keyboard
else
    matchbox-keyboard &
fi
EOF
    chmod +x "$toggle_script"

    mkdir -p /usr/local/share/applications
    local desktop_file="/usr/local/share/applications/toggle-matchbox-keyboard.desktop"
    cat > "$desktop_file" <<'EOF'
[Desktop Entry]
Name=Toggle Matchbox Keyboard
Comment=Toggle Matchbox Keyboard
Exec=toggle-matchbox-keyboard.sh
Type=Application
Icon=matchbox-keyboard.png
Categories=Panel;Utility;MB
EOF

    # Inject panel launch button into LXPanel if config exists
    local panel_candidates=(
        "${TARGET_HOME}/.config/lxpanel/LXDE-pi/panels/panel"
        "/etc/xdg/lxpanel/LXDE-pi/panels/panel"
    )
    local injected=0
    for pfile in "${panel_candidates[@]}"; do
        if [[ -f "$pfile" ]]; then
            backup_file "$pfile"
            if ! grep -q "toggle-matchbox-keyboard.desktop" "$pfile"; then
                if grep -q "type=launchbar" "$pfile"; then
                    awk '
                        /type=launchbar/ { in_lb=1 }
                        in_lb && /Config[[:space:]]*\{/ {
                            print
                            print "    Button {"
                            print "      id=/usr/local/share/applications/toggle-matchbox-keyboard.desktop"
                            print "    }"
                            in_lb=0
                            next
                        }
                        { print }
                    ' "$pfile" > "${pfile}.tmp" && mv "${pfile}.tmp" "$pfile"
                    [[ "$pfile" == "${TARGET_HOME}"* ]] && chown "${TARGET_USER}:${TARGET_USER}" "$pfile"
                    log_ok "Added virtual keyboard button to ${pfile}"
                    injected=1
                    break
                fi
            else
                log_info "Virtual keyboard button already present in ${pfile}"
                injected=1
                break
            fi
        fi
    done

    if [[ $injected -eq 0 ]]; then
        log_warn "LXPanel config not yet initialized (normal before first desktop login). Desktop entry is ready at ${desktop_file}."
    fi
}

# ------------------------------------------------------------------------------
# Mode-Specific Workflows
# ------------------------------------------------------------------------------
run_bookworm_desktop() {
    log_info "Running Mode: Trixie / Bookworm Desktop (Wiki 3.1.1)"
    install_waveshare35a_dtbo
    configure_boot_config "480 320" 1 "$ENABLE_CAMERA"
    configure_bookworm_x11_autostart
    configure_touchscreen
}

run_bookworm_lite() {
    log_info "Running Mode: Trixie / Bookworm Lite — All Pi Versions (Wiki 3.1.2)"
    apt-get update
    if [[ $SKIP_UPGRADE -eq 0 ]]; then
        DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
        DEBIAN_FRONTEND=noninteractive apt-get full-upgrade -y
    else
        log_info "Skipping apt upgrade/full-upgrade (--skip-upgrade)."
    fi

    log_info "Installing minimal Xorg + LightDM + Raspberry Pi UI..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends xserver-xorg xinit
    DEBIAN_FRONTEND=noninteractive apt-get install -y lightdm raspberrypi-ui-mods

    if [[ $INSTALL_BROWSER -eq 1 ]]; then
        log_info "Installing Chromium browser..."
        DEBIAN_FRONTEND=noninteractive apt-get install -y chromium || \
        DEBIAN_FRONTEND=noninteractive apt-get install -y chromium-browser || \
        log_warn "Could not install chromium/chromium-browser."
    fi

    install_waveshare35a_dtbo
    configure_boot_config "640 480" 0 "$ENABLE_CAMERA"
    configure_bookworm_x11_autostart
    configure_touchscreen
}

run_bullseye_64() {
    log_info "Running Mode: Bullseye 64-bit with FBCP (Wiki 3.2)"
    install_waveshare35a_dtbo
    configure_boot_config "480 320" 1 0
    configure_touchscreen

    log_info "Building and installing rpi-fbcp..."
    apt-get install -y cmake build-essential unzip wget libraspberrypi-dev || \
    apt-get install -y cmake build-essential unzip wget

    local workdir
    workdir="$(mktemp -d)"
    trap 'rm -rf "$workdir"' RETURN

    wget -q --show-progress -O "${workdir}/Rpi-fbcp.zip" "$WAVESHARE_FBCP_URL"
    unzip -qo "${workdir}/Rpi-fbcp.zip" -d "$workdir"

    local fbcp_src
    fbcp_src="$(find "$workdir" -maxdepth 2 -type d -iname '*fbcp*' | head -n 1 || true)"
    if [[ -z "$fbcp_src" ]]; then
        log_err "Could not locate rpi-fbcp source directory."
        exit 1
    fi

    mkdir -p "${fbcp_src}/build"
    (
        cd "${fbcp_src}/build"
        cmake ..
        make -j"$(nproc)"
        install -m 755 fbcp /usr/local/bin/fbcp
    )
    log_ok "Installed /usr/local/bin/fbcp"

    # Configure /etc/rc.local autostart
    local rc_local="/etc/rc.local"
    if [[ ! -f "$rc_local" ]]; then
        cat > "$rc_local" <<'EOF'
#!/bin/sh -e
exit 0
EOF
        chmod +x "$rc_local"
    fi
    backup_file "$rc_local"
    strip_managed_block "$rc_local"

    local tmp
    tmp="$(mktemp)"
    awk -v begin="$MARKER_BEGIN" -v end="$MARKER_END" '
        /^[[:space:]]*exit 0/ && !inserted {
            print begin
            print "sleep 7"
            print "/usr/local/bin/fbcp &"
            print end
            inserted=1
        }
        { print }
        END {
            if (!inserted) {
                print begin
                print "sleep 7"
                print "/usr/local/bin/fbcp &"
                print end
                print "exit 0"
            }
        }
    ' "$rc_local" > "$tmp"
    cat "$tmp" > "$rc_local"
    chmod +x "$rc_local"
    rm -f "$tmp"
    log_ok "Configured fbcp auto-start in ${rc_local}"
}

run_legacy_lcdshow() {
    log_info "Running Mode: Bullseye 32-bit / Buster via waveshare/LCD-show (Wiki 3.3)"
    apt-get update -qq
    apt-get install -y git

    local repo_dir="/opt/waveshare-LCD-show"
    if [[ -d "${repo_dir}/.git" ]]; then
        git -C "$repo_dir" pull --ff-only || true
    else
        rm -rf "$repo_dir"
        git clone --depth 1 "$WAVESHARE_LCDSHOW_REPO" "$repo_dir"
    fi

    chmod +x "${repo_dir}/LCD35-show"
    backup_file "$CONFIG_TXT"

    local args=()
    if [[ $IS_DESKTOP -eq 0 ]]; then
        args+=("lite")
    fi
    if [[ "$ROTATE" != "0" ]]; then
        args+=("$ROTATE")
    fi

    log_info "Running ${repo_dir}/LCD35-show ${args[*]}..."
    if [[ $NO_REBOOT -eq 1 ]]; then
        # Prevent LCD35-show from forcing an immediate reboot if --no-reboot was requested
        local patched="${repo_dir}/LCD35-show.noreboot"
        sed 's/^[[:space:]]*sudo[[:space:]]\+reboot/# reboot suppressed (--no-reboot)/g; s/^[[:space:]]*reboot/# reboot suppressed (--no-reboot)/g' \
            "${repo_dir}/LCD35-show" > "$patched"
        chmod +x "$patched"
        (cd "$repo_dir" && bash "$patched" "${args[@]}")
    else
        (cd "$repo_dir" && bash ./LCD35-show "${args[@]}")
    fi
}

# ------------------------------------------------------------------------------
# Maintenance: --fix-ads7846 & --uninstall
# ------------------------------------------------------------------------------
fix_ads7846() {
    log_info "Removing dtoverlay=ads7846 from ${CONFIG_TXT} (Wiki 3.3.1 apt upgrade fix)..."
    init_backup_dir
    backup_file "$CONFIG_TXT"
    sed -i '/^[[:space:]]*dtoverlay=ads7846/d' "$CONFIG_TXT"
    log_ok "Removed dtoverlay=ads7846 lines from ${CONFIG_TXT}."
}

run_uninstall() {
    log_info "Uninstalling Waveshare 3.5inch RPi LCD (A) configuration..."
    strip_managed_block "$CONFIG_TXT"
    restore_commented_config_lines "$CONFIG_TXT"
    strip_managed_block "${TARGET_HOME}/.bash_profile"
    strip_managed_block "/etc/rc.local"

    rm -f /usr/share/X11/xorg.conf.d/99-calibration.conf
    rm -f /usr/share/X11/xorg.conf.d/99-fbturbo.~
    rm -f /etc/X11/xorg.conf.d/98-spi-screen.conf
    rm -f /usr/local/bin/fbcp
    rm -f /usr/bin/toggle-matchbox-keyboard.sh
    rm -f /usr/local/share/applications/toggle-matchbox-keyboard.desktop

    if [[ -f /usr/share/X11/xorg.conf.d/99-fbturbo.conf.bak ]]; then
        mv -f /usr/share/X11/xorg.conf.d/99-fbturbo.conf.bak /usr/share/X11/xorg.conf.d/99-fbturbo.conf
    fi

    if [[ -d "${BACKUP_BASE}/latest" ]]; then
        log_info "Original file snapshots remain available in: $(readlink -f "${BACKUP_BASE}/latest")"
    fi
    log_ok "Uninstall completed. Reboot to return to normal HDMI output."
}

# ------------------------------------------------------------------------------
# Main Entrypoint
# ------------------------------------------------------------------------------
main() {
    parse_args "$@"

    if [[ $EUID -ne 0 && $DRY_RUN -eq 0 ]]; then
        log_err "Please run this script with sudo or as root."
        exit 1
    fi

    detect_environment
    print_summary

    if [[ $DRY_RUN -eq 1 ]]; then
        log_info "[DRY-RUN] No files were modified."
        exit 0
    fi

    if [[ $DO_FIX_ADS7846 -eq 1 ]]; then
        fix_ads7846
        exit 0
    fi

    if [[ $DO_UNINSTALL -eq 1 ]]; then
        run_uninstall
        if [[ $NO_REBOOT -eq 0 ]]; then
            log_info "Rebooting in 5 seconds... (Ctrl+C to cancel)"
            sleep 5
            reboot
        fi
        exit 0
    fi

    init_backup_dir

    case "$RESOLVED_MODE" in
        bookworm-desktop) run_bookworm_desktop ;;
        bookworm-lite)    run_bookworm_lite ;;
        bullseye-64)      run_bullseye_64 ;;
        legacy-lcdshow)   run_legacy_lcdshow ;;
    esac

    if [[ $ENABLE_KEYBOARD -eq 1 ]]; then
        install_virtual_keyboard
    fi

    echo ""
    log_ok "Setup completed successfully! Backups saved to: ${BACKUP_DIR}"
    if [[ $ENABLE_CAMERA -eq 1 ]]; then
        log_info "Camera test command after reboot: libcamera-hello --qt-preview"
    fi
    log_info "To fine-tune touch calibration later: Menu -> Preferences -> Calibrate Touchscreen"

    if [[ $NO_REBOOT -eq 0 ]]; then
        log_info "Rebooting in 5 seconds... (Press Ctrl+C to cancel)"
        sleep 5
        reboot
    else
        log_info "Automatic reboot skipped (--no-reboot). Please run 'sudo reboot' to apply changes."
    fi
}

main "$@"
