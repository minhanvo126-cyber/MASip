<p align="center">
  <img src="Resources/AppIcon-1024.png" width="96" height="96" alt="MASip App Icon" />
</p>

<h1 align="center">MASip — Free Open-Source SIP Softphone for macOS</h1>

<p align="center">
  Native SwiftUI + AppKit SIP softphone powered by static C <strong>PJSIP 2.15.1</strong> (OpenSSL 3, Opus, G.729).<br/>
  A fast, zero-dependency, privacy-first alternative to Zoiper for Apple Silicon &amp; Intel Macs.
</p>

<p align="center">
  <a href="https://ma-sip.vercel.app"><img src="https://img.shields.io/badge/Website-ma--sip.vercel.app-0A66FF?style=flat" alt="Website" /></a>
  <a href="https://github.com/minhanvo126-cyber/MASip/releases/tag/v1.0.0"><img src="https://img.shields.io/badge/Download-v1.0.0%20Universal%20DMG-059669?style=flat" alt="Download v1.0.0" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPLv3" /></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20Universal%20(arm64%20%2B%20x86__64)-black.svg" alt="macOS 13+ Universal" />
</p>

---

## Why MASip?

Windows users have **MicroSIP** — lightweight, free, and reliable. On macOS, most VoIP softphones lock basic call-center capabilities like blind transfer, call recording, or G.729 behind expensive paid upgrades.

**MASip** brings a native, self-contained SIP softphone to macOS under **GNU GPLv3**:

- **Zero dependencies Universal `.dmg`:** Statically links `pjproject 2.15.1`, `OpenSSL 3` (TLS/SRTP), `Opus`, and `libbcg729` (G.729) inside a single bundle for both Apple Silicon (`M1/M2/M3/M4`) and Intel Macs.
- **Call-center ready:** Up to 8 concurrent lines, Blind Transfer + configurable Quick Transfer Queues, DTMF transfer fallback (`*2` / `##`), Attended Transfer, 3-Way Conference, Auto-Answer (with `Call-Info` / `Alert-Info`), DND (`486 Busy`), and **Proactive Mic Mute** (`Cmd+M`).
- **macOS Audio discipline:** Independent `Microphone`, `Speaker`, and `Ring Device` routing, CoreAudio hot-plug recovery, perceptual logarithmic Mic/Speaker gain sliders, software AEC (`PJMEDIA_ECHO_SPEEX`) that prevents macOS audio ducking, and optional local `.m4a` AAC recording (`Cmd+Shift+R`, OFF by default).
- **Privacy & native UX:** Compact `330 x 540 pt` window with Always-on-Top, menu bar status dot & missed call badge, non-stealing `NSPanel` incoming call alert, `tel:` / `sip:` URL handling, Keychain password storage, local SQLite logs, and bilingual **English + Vietnamese** UI.

---

## Download & First-Launch Setup

👉 **[Download MASip v1.0.0 (Universal DMG)](https://github.com/minhanvo126-cyber/MASip/releases/tag/v1.0.0)**  
🌐 **Project Website:** [https://ma-sip.vercel.app](https://ma-sip.vercel.app)

1. Open `MASip-Universal.dmg` and drag `MASip.app` to `Applications`.
2. On macOS Sequoia (15+), if Gatekeeper shows *"MASip Not Opened"* (before an Apple Developer Notarization ID is funded):
   - Click **Done** → open **System Settings → Privacy & Security** → click **Open Anyway**, **or**
   - Run once in Terminal: `xattr -cr /Applications/MASip.app`

---

## Support the Project & Custom Business Builds

MASip is 100% free under GPLv3 with zero ads inside the app. Community donations go directly toward maintaining the **$99/year Apple Developer ID** so MASip can be notarized by Apple and install cleanly without Gatekeeper warnings:

- **Bank Transfer (VietQR — Vietnam):** Techcombank — Account `3939392279` (`VO MINH AN`) — QR available on [ma-sip.vercel.app/#support](https://ma-sip.vercel.app/#support)
- **Crypto (BEP20 / BNB Smart Chain — Global):** `0xED3bAfbfc73dfbbC5b7D0a3905d07e0f5769e646` (USDT / USDC / BNB)
- **Custom Branded Builds:** Need MASip packaged with your company logo, pre-configured Cloud PBX defaults, and team transfer queues? Reach out via [ma-sip.vercel.app/#support](https://ma-sip.vercel.app/#support) or open an issue.

---

## Building from Source (macOS 13+, Xcode 15+)

```bash
# 1. Install static build dependencies once via Homebrew
brew install openssl@3 opus libbcg729 cmake pkg-config autoconf automake

# 2. Make build scripts executable
chmod +x scripts/build_pjsip.sh scripts/build_macos.sh scripts/generate_icns.sh

# 3. Compile static PJSIP + Release MASip.app + Universal or native .dmg
./scripts/build_macos.sh --arch arm64
# Optional fast subsequent rebuilds:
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

- **Tải bản mới nhất (`v1.0.0`):** [GitHub Releases v1.0.0](https://github.com/minhanvo126-cyber/MASip/releases/tag/v1.0.0) | Website: [ma-sip.vercel.app](https://ma-sip.vercel.app)
- **Nhẹ & Độc lập:** Đóng gói tĩnh `PJSIP 2.15.1`, `OpenSSL 3`, `Opus`, `G.729` — người dùng cuối chỉ cần tải `MASip-Universal.dmg` về dùng, không cần cài Homebrew.
- **Đầy đủ tính năng CSKH:** Tối đa 8 line, Blind Transfer + Queue chuyển nhanh, DTMF fallback (`*2`/`##`), Auto-Answer, DND, Tắt Mic chủ động (`Cmd+M`), tách riêng Mic / Loa thoại / Loa chuông, ghi âm `.m4a` (`Cmd+Shift+R`), song ngữ **Anh – Việt** trong **Cài đặt → Hệ thống**.
- **Ủng hộ dự án (quỹ chứng chỉ Apple Developer $99/năm):** Techcombank `3939392279` (`VO MINH AN`) hoặc ví Crypto BEP20 `0xED3bAfbfc73dfbbC5b7D0a3905d07e0f5769e646`.

---

## License

Licensed under the **GNU General Public License v3.0 (GPLv3)** — see [LICENSE](LICENSE). Static third-party media/SIP dependencies include `pjproject` and `libbcg729`.
