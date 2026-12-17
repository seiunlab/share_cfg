# Waveshare 3.5inch RPi LCD (A) — Auto Setup

[Waveshare 公式 Wiki (3.5inch RPi LCD (A))](https://www.waveshare.com/wiki/3.5inch_RPi_LCD_(A)) に記載されている **全 Raspberry Pi / 全 OS 向けの手順を1本のスクリプトに統合・自動化** したセットアップツールです。

GitHub にアップロードすれば、Raspberry Pi 上からワンライナーでダウンロード＆適用できます。

---

## ワンライナー実行（GitHub 公開後）

`<USER>/<REPO>` をご自身の GitHub ユーザー名・リポジトリ名に置き換えて実行してください。

### 標準セットアップ（OS・機種・Desktop/Lite を自動判定）
```bash
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash
```

### オプション付き実行例
```bash
# 画面を180度回転 + 仮想キーボードをインストール
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash -s -- --rotate 180 --keyboard

# Raspberry Pi OS Lite + Chromium ブラウザ同梱
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash -s -- --with-browser

# Bookworm / Trixie でカメラ併用設定を有効化
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash -s -- --camera

# 事前確認のみ（変更なし）
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | bash -s -- --dry-run

# アンインストール（HDMI 出力へ復帰）
curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/setup-waveshare35a.sh | sudo bash -s -- --uninstall
```

---

## 自動対応している Wiki セクション一覧

| OS / 環境 | 自動選択モード | 自動化される内容 |
| :--- | :--- | :--- |
| **Trixie / Bookworm (Desktop)**<br>Raspberry Pi 4 / Pi 5 等 | `bookworm-desktop` | `waveshare35a.dtbo` 配置、`config.txt` 編集（`vc4-kms-v3d` コメントアウト＋解像度設定）、`~/.bash_profile` の tty1 限定 `startx` 自動起動、`99-fbturbo.~`、CLI 自動ログイン (`B2`)・X11 切替 (`W1`)、タッチ補正 (`evdev` + `xinput-calibrator` + `99-calibration.conf`) |
| **Trixie / Bookworm (Lite)**<br>全 Raspberry Pi 機種 | `bookworm-lite` | システム更新、最小 GUI 導入 (`xserver-xorg`, `xinit`, `lightdm`, `raspberrypi-ui-mods`, 任意で Chromium)、`640x480` 設定＋上記ドライバ・タッチ・自動起動設定 |
| **Bullseye 64-bit** | `bullseye-64` | `waveshare35a.dtbo` 配置、`config.txt` 編集、タッチ補正、`rpi-fbcp` の自動ビルド＆インストール、`/etc/rc.local` への `fbcp &` 自動起動登録 |
| **Bullseye 32-bit / Buster** | `legacy-lcdshow` | `waveshare/LCD-show` クローンおよび `LCD35-show` の自動実行（Lite / 回転指定対応） |

---

## オプション一覧

| オプション | 説明 |
| :--- | :--- |
| `--mode <mode>` | 自動判定を上書き (`auto`, `bookworm-desktop`, `bookworm-lite`, `bullseye-64`, `legacy-lcdshow`) |
| `--rotate <0\|90\|180\|270>` | 画面回転角度を指定（`dtoverlay` とタッチキャリブレーションを同期設定） |
| `--camera` | Trixie/Bookworm でのカメラ併用設定（`vc4-kms-v3d` + `98-spi-screen.conf`）を追加 |
| `--keyboard` | 仮想キーボード (`matchbox-keyboard`) とトグルボタンを自動導入 |
| `--with-browser` | `bookworm-lite` 時に Chromium を同時インストール |
| `--user <name>` | `.bash_profile` / 自動ログインの対象ユーザーを指定（省略時は自動検出） |
| `--skip-upgrade` | `bookworm-lite` 時の `apt upgrade / full-upgrade` をスキップ |
| `--no-reboot` | 完了後の自動再起動を抑止 |
| `--fix-ads7846` | Bullseye 32-bit/Buster で `apt upgrade` 後に画面が映らなくなった際の `dtoverlay=ads7846` 削除修正 |
| `--uninstall` | 本スクリプトが追加した設定を撤去し、通常出力へ戻す |
| `--dry-run` | 変更を加えずに検出結果のみ表示 |

---

## 公式 Wiki 手順からの改良ポイント

1. **SSH ログイン遅延・フリーズの回避**  
   公式手順の `~/.bash_profile` は無条件に `startx` を実行するため SSH 接続時に遅延やエラーが発生しますが、本スクリプトは **ローカルの `/dev/tty1` かつ非 SSH 接続時のみ `startx` を起動** するようガードしています。
2. **`pi` 以外のユーザー名に対応**  
   Bookworm 以降で推奨される任意ユーザー名を `$SUDO_USER` から自動検出し、`.bash_profile` および `getty@tty1` 自動ログイン設定へ反映します。
3. **冪等性・自動バックアップ**  
   編集したファイルは `/var/backups/waveshare35a-setup/<日時>/` へ自動退避され、設定ブロックにマーカーを付与するため何度実行しても重複追記されません。
4. **`toggle-matchbox-keyboard.sh` の構文バグ修正**  
   公式 Wiki に記載されている `if [ ! - e $PID ]` のスペース誤記を修正し、確実にトグル動作するようにしています。
