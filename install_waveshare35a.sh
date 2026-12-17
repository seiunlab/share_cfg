#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -ne 0 ]]; then
  echo "エラー: sudo を付けて実行してください (例: sudo bash $0)" >&2
  exit 1
fi

TARGET_USER="${SUDO_USER:-pi}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [[ -z "$TARGET_HOME" || ! -d "$TARGET_HOME" ]]; then
  echo "エラー: ユーザー ${TARGET_USER} のホームディレクトリが見つかりません。" >&2
  exit 1
fi

echo "=== [1/5] 必要パッケージの導入と waveshare35a.dtbo の配置 ==="
apt-get update
apt-get install -y unzip cmake wget xserver-xorg-input-evdev xinput-calibrator

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

wget -qO "${TMP_DIR}/Waveshare35a.zip" "https://files.waveshare.com/wiki/common/Waveshare35a.zip"
unzip -oq "${TMP_DIR}/Waveshare35a.zip" -d "$TMP_DIR"

if [[ -d /boot/firmware/overlays ]]; then
  OVERLAY_DIR="/boot/firmware/overlays"
else
  OVERLAY_DIR="/boot/overlays"
fi
cp -f "${TMP_DIR}/waveshare35a.dtbo" "${OVERLAY_DIR}/"

echo "=== [2/5] config.txt の編集 ==="
CONFIG_TXT="/boot/firmware/config.txt"
[[ -f "$CONFIG_TXT" ]] || CONFIG_TXT="/boot/config.txt"

cp -n "$CONFIG_TXT" "${CONFIG_TXT}.waveshare.bak"

# Wiki の「FBCP CLOSE.jpg」に該当する KMS / framebuffer 指定をコメントアウト
sed -i -E 's/^[[:space:]]*(dtoverlay=vc4-kms-v3d.*)/#\1/' "$CONFIG_TXT"
sed -i -E 's/^[[:space:]]*(max_framebuffers=2.*)/#\1/' "$CONFIG_TXT"

if ! grep -q "# --- Waveshare 3.5inch RPi LCD (A) ---" "$CONFIG_TXT"; then
  cat <<'EOF' >> "$CONFIG_TXT"

# --- Waveshare 3.5inch RPi LCD (A) ---
[all]
dtparam=spi=on
dtoverlay=waveshare35a
hdmi_force_hotplug=1
max_usb_current=1
hdmi_group=2
hdmi_mode=1
hdmi_mode=87
hdmi_cvt 480 320 60 6 0 0 0
hdmi_drive=2
display_rotate=0
# --- End Waveshare 3.5inch RPi LCD (A) ---
EOF
fi

echo "=== [3/5] 起動時の X11 自動スタート設定 ==="
BASH_PROFILE="${TARGET_HOME}/.bash_profile"
touch "$BASH_PROFILE"

# SSH ログイン時の遅延・エラーを避けるため、ローカルの tty1 でのみ startx を起動
if ! grep -q "FRAMEBUFFER=/dev/fb1" "$BASH_PROFILE"; then
  cat <<'EOF' >> "$BASH_PROFILE"

# --- Waveshare 3.5inch RPi LCD (A) ---
if [ -z "$SSH_CLIENT" ] && [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ]; then
  export FRAMEBUFFER=/dev/fb1
  startx 2> /tmp/xorg_errors
fi
EOF
  chown "${TARGET_USER}:${TARGET_USER}" "$BASH_PROFILE"
fi

mkdir -p /usr/share/X11/xorg.conf.d
cat <<'EOF' > /usr/share/X11/xorg.conf.d/99-fbturbo.~
Section "Device"
    Identifier "Allwinner A10/A13 FBDEV"
    Driver "fbturbo"
    Option "fbdev" "/dev/fb0"
    Option "SwapbuffersWait" "true"
EndSection
EOF

echo "=== [4/5] CLI 自動ログインと X11 (Wayland 無効化) の設定 ==="
raspi-config nonint do_boot_behaviour B2
raspi-config nonint do_wayland W1

# pi 以外のユーザー名でも自動ログインできるよう補正
AUTOLOGIN_CONF="/etc/systemd/system/getty@tty1.service.d/autologin.conf"
if [[ -f "$AUTOLOGIN_CONF" ]]; then
  sed -i -E "s/--autologin [^ ]+/--autologin ${TARGET_USER}/" "$AUTOLOGIN_CONF"
fi

echo "=== [5/5] タッチパネル (ADS7846) の設定 ==="
if [[ -f /usr/share/X11/xorg.conf.d/10-evdev.conf ]]; then
  cp -rf /usr/share/X11/xorg.conf.d/10-evdev.conf /usr/share/X11/xorg.conf.d/45-evdev.conf
fi

cat <<'EOF' > /usr/share/X11/xorg.conf.d/99-calibration.conf
Section "InputClass"
    Identifier "calibration"
    MatchProduct "ADS7846 Touchscreen"
    Option "Calibration" "3932 300 294 3801"
    Option "SwapAxes" "1"
    Option "EmulateThirdButton" "1"
    Option "EmulateThirdButtonTimeout" "1000"
    Option "EmulateThirdButtonMoveThreshold" "300"
EndSection
EOF

echo "=== 設定が完了しました。'sudo reboot' で再起動してください ==="
