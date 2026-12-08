<p align="center">
  <img src="Resources/AppIcon-1024.png" width="96" height="96" alt="MASip App Icon" />
</p>

<h1 align="center">MASip — Free Open-Source SIP Softphone for macOS</h1>

<p align="center">
  Native SwiftUI + AppKit SIP softphone powered by static C <strong>PJSIP 2.15.1</strong> (OpenSSL 3, Opus, G.729).<br/>
  Built as a free, fast, privacy-first alternative to Zoiper for Apple Silicon &amp; Intel Macs.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPLv3" /></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20Universal%20(arm64%20%2B%20x86__64)-black.svg" alt="macOS 13+ Universal" />
  <a href="https://buymeacoffee.com/masip"><img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support%20Apple%20Signing-FFDD00?logo=buymeacoffee&logoColor=000000" alt="Buy Me a Coffee" /></a>
</p>

---

## Why MASip?

Windows users have **MicroSIP** — lightweight, free, and reliable. macOS users mostly face paid upgrades (`Zoiper`, `Bria`) just for blind transfer, call recording, or G.729.

**MASip** brings a native, zero-dependency SIP softphone to macOS under **GNU GPLv3**:

- **Zero dependencies Universal `.dmg`:** Statically links `pjproject 2.15.1`, `OpenSSL 3` (TLS/SRTP), `Opus`, and `libbcg729` (G.729) for both Apple Silicon (`M1/M2/M3/M4`) and Intel Macs.
- **Call-center ready:** Up to 8 concurrent lines, Blind Transfer + configurable Quick Transfer Queues + DTMF transfer fallback (`*2` / `##`), Attended Transfer, Conference merge, Auto-Answer (supports `Call-Info` / `Alert-Info`), DND (`486 Busy`), and **Proactive Mic Mute** (`Cmd+M`).
- **macOS Audio discipline:** Independent `Microphone`, `Speaker`, and `Ring Device` routing, CoreAudio hot-plug recovery, perceptual logarithmic Mic/Speaker gain sliders, software AEC without system audio ducking, and optional local `.m4a` AAC call recording (`Cmd+Shift+R`, OFF by default).
- **Privacy & native UX:** `330 x 540 pt` main window with Always-on-Top, menu bar status dot & missed badge, non-stealing `NSPanel` incoming call alert, `tel:` / `sip:` URL handling, Keychain password storage, and local SQLite logs. Bilingual **English + Vietnamese** UI.

---

## Download & First-Launch Setup

1. Download **`MASip-Universal.dmg`** from [GitHub Releases](../../releases).
2. Drag `MASip.app` to `Applications`.
3. On macOS Sequoia (15+), if Gatekeeper shows *"MASip Not Opened"* (before an Apple Developer Notarization ID is funded):
   - Click **Done** → open **System Settings → Privacy & Security** → click **Open Anyway**, **or**
   - Run once in Terminal: `xattr -cr /Applications/MASip.app`

---

## Support the Project (Buy Me a Coffee) & Custom Business Builds

MASip is 100% free under GPLv3 — no ads inside the app and no locked basic features.

- ☕ **Buy Me a Coffee:** Donations directly fund the **$99/year Apple Developer ID** so MASip can be notarized by Apple and install without Gatekeeper warnings: [buymeacoffee.com/masip](https://buymeacoffee.com/masip) *(update with your Buy Me a Coffee URL before launch)*.
- 🏢 **Custom Branded Builds:** Need MASip pre-configured with your company icon, default Cloud PBX preset, and team transfer queues? Open an issue or reach out via the website in [`website/`](website/).

---

## Building from Source (macOS 13+, Xcode 15+)

```bash
# 1. Install static build dependencies once via Homebrew
brew install openssl@3 opus libbcg729 cmake pkg-config autoconf automake

# 2. Make build scripts executable
chmod +x scripts/build_pjsip.sh scripts/build_macos.sh scripts/generate_icns.sh

# 3. Compile static PJSIP + Release MASip.app + Universal or native .dmg
./scripts/build_macos.sh --arch arm64
# Optional subsequent fast rebuilds:
./scripts/build_macos.sh --arch arm64 --skip-pjsip
```

### Run Unit Tests & Local Mock SIP Server

```bash
# Stub C unit tests (instant, no PJSIP build required)
swift test

# Real static PJSIP unit tests (after build_pjsip.sh)
MASIP_USE_REAL_PJSIP=1 MASIP_PJSIP_PREFIX="$PWD/.build-deps/install/$(uname -m)" swift test

# Test calls locally without a live PBX
python3 scripts/mock_sip_server.py --host 127.0.0.1 --port 5060
```

---

## Phiên bản Tiếng Việt (Tóm tắt)

**MASip** là phần mềm gọi điện SIP mã nguồn mở miễn phí (giấy phép **GPLv3**) viết native cho macOS (hỗ trợ cả chip M1–M4 và Intel):

- **Nhẹ & Độc lập:** Đóng gói sẵn PJSIP 2.15.1, OpenSSL 3, Opus, G.729 — người dùng cuối chỉ cần tải `MASip-Universal.dmg` về dùng, không cần cài Homebrew.
- **Đủ tính năng CSKH:** Tối đa 8 line, Blind Transfer + Queue chuyển nhanh, DTMF fallback (`*2`/`##`), Auto-Answer, DND, Tắt Mic chủ động (`Cmd+M`), tách riêng Mic / Loa thoại / Loa chuông, ghi âm `.m4a` (`Cmd+Shift+R`), song ngữ **Anh – Việt** trong **Cài đặt → Hệ thống**.
- **Ủng hộ dự án:** Mọi đóng góp qua **Buy Me a Coffee** dùng để duy trì chứng chỉ Apple Developer Notarization ($99/năm) giúp cài app không còn cảnh báo Gatekeeper.

---

## License

Licensed under the **GNU General Public License v3.0 (GPLv3)** — see [LICENSE](LICENSE). Static third-party media/SIP dependencies include `pjproject` and `libbcg729`.
