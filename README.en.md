# LightDesk

**Open your Ubuntu desktop on a Mac with your existing SSH setup.**

You built the app over SSH. Now see it running on the same machine. LightDesk sends video and input over a single SSH connection using your existing keys and jump hosts. No extra ports to open.

[**Download for Mac · 2.96 MiB**](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-universal.dmg) · [**All downloads**](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) · [中文](README.md) · [SSH setup](docs/guide.md#mac-的-ssh-主机按钮) · [Benchmarks](docs/validation-0.4.1.md) · [Apache-2.0](LICENSE)

![Illustration of an Ubuntu session over SSH in a native LightDesk window on macOS](docs/press/lightdesk-en.svg)

## Download the 0.4.1 preview

| Platform | Download | Get started |
| --- | --- | --- |
| macOS 13+ | [Universal DMG](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-universal.dmg) · [Apple Silicon tar.xz · 0.98 MiB](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-arm64.tar.xz) | Drag LightDesk into Applications. Ad hoc signed, not notarized. macOS may block launch |
| Ubuntu | [22.04+ AMD64](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/lightdesk_0.4.1_amd64.deb) · [24.04+ ARM64](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/lightdesk_0.4.1_arm64.deb) | Run `sudo apt install ./lightdesk_0.4.1_$(dpkg --print-architecture).deb` in the download folder. Includes host, viewer and SSH worker |
| Windows x64 | [Setup](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Windows-x64-Setup.exe) · [Portable ZIP](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Windows-x64.zip) | Use the Start menu or unzip and run LightDesk.exe. Unsigned. Requires Media Foundation |
| Android 8+ ARM64 | [Signed APK](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Android-arm64.apk) | Install and paste an LD2 invitation from the host |
| iPhone / iPad 17+ | [Unsigned IPA](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-iOS-unsigned.ipa) | Requires developer signing and provisioning. No public TestFlight build yet |
| Web | [Standalone HTML](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1.html) | Save and open in desktop Chromium |

Windows and mobile builds are viewers awaiting end-to-end device tests. [Release notes](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) · [SHA-256 checksums](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/SHA256SUMS-binaries.txt) · [Source ZIP](https://github.com/sontianye/LightDesk/archive/refs/tags/v0.4.1.zip)

[Code signing policy](SECURITY.md#code-signing-policy) · [Windows privacy policy](SECURITY.md#windows-privacy-policy)

## From a local demo to your own machine

1. **Try the native viewer.** Click the display icon in the menu bar and choose **在本机试用原生演示** (local demo). Scroll in an AppKit window with VideoToolbox hardware decoding. The demo needs no second machine, browser, screen recording or accessibility permission. The Mac UI is in Chinese.
2. **Set up SSH once.** Check that you can log in non-interactively from your Mac and that the Ubuntu user has a graphical session open. After installing the DEB, follow the [setup commands](docs/guide.md#mac-的-ssh-主机按钮) to link the worker for your Ubuntu user and map your SSH alias to a Mac button.
3. **Click the host button to take control.** Reopen LightDesk after setup. Start at 1080p60. On X11, choose **Mac 输入** to compose Chinese locally or **远端按键** to use the remote keyboard and input method. Wayland requires approval at the host.

To check logs on another host, press **⌘N**. Each window has its own connection and quality settings. **⌘W** closes only the current window. Sessions to the same desktop still share the pointer and clipboard.

**Clipboard privacy.** Mac composition and multiline paste temporarily use the remote X11 clipboard. History tools may retain the text. Use remote key events for passwords. [Input details](docs/guide.md#在-ubuntu-上输入中文)

## Pair by invitation over WebRTC

On another Mac choose **测试公网连接 · 合成画面** (pair with a synthetic demo). On Ubuntu, install the DEB and run `lightdesk --direct --demo` from the logged-in desktop. Paste the LD2 code into the viewer.

Start in view-only mode when sharing a real desktop. **Anyone with the code can reconnect while sharing is active.** Revoke it on the host with **停止并撤销授权** on Mac or Ctrl+C on Ubuntu. [Security and privacy](SECURITY.md)

LD2 uses public test signaling and attempts a direct connection without a VPN. Restrictive NAT or UDP policies can prevent a connection. Native viewers have no relay fallback. SSH sessions skip public signaling.

## Platform support

| Platform | Role | Current limits |
| --- | --- | --- |
| macOS 13+ | Host and viewer | Tested on Apple Silicon. One active session per LD2 host process |
| Ubuntu | Host and GTK viewer | Mac to Ubuntu over SSH supports H.264 up to 4K. Local text composition and multiline paste require X11 |
| iPhone, iPad, Android, Windows | Native viewers | Builds pending device testing. Windows supports H.264 only |
| Browser | Optional standalone HTML viewer | Supports your own TURN server |

## What we measured

**Mac to Ubuntu over SSH.** One Mac process received two simultaneous 720p synthetic streams from separate Ubuntu hosts. Closing one window left the other playing. We also tested keyboard and pointer input on an isolated X11 display.

**Mac to Mac over local WebRTC.** When the entire viewport scrolls vertically, the Apple viewer can reuse matching rows and receive just the newly exposed rows. The host falls back to video when the content diverges. The following numbers apply to this path only.

| Single-stream synthetic scroll | Median frames submitted per second |
| --- | ---: |
| 5120 × 2880 at a 60 FPS target | **59.89** |
| 2560 × 1440 at a 120 FPS target | **119.77** |

Three trials per mode on one M3 Pro using local WebRTC, an H.265 base and scroll updates. We measured offscreen frame submission. These runs did not measure physical refresh, capture of a live desktop, two simultaneous full-rate sessions, 5K120 or WAN connectivity. [Raw runs and reproduction steps](docs/validation-0.4.1.md)

## Development

Run `make test` for core checks, `make mac-test` on a Mac with a graphical session, and `make source` to build the source archive. See the [Rust WebRTC client](src/client.rs), [AppKit windows](native/mac/Viewer.swift), [Linux worker](native/linux.py) and [scroll reconstruction](native/apple/Scroll.swift).

[Contributing](CONTRIBUTING.md) · [Report an issue](https://github.com/sontianye/LightDesk/issues/new/choose) · [Changelog](CHANGELOG.md)
