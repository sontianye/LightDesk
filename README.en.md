# LightDesk

**Open your Ubuntu desktop on a Mac with your existing SSH setup.**

You built the app over SSH. Now see it running on the same machine. LightDesk sends video and input over a single SSH connection using your existing keys and jump hosts. No extra ports to open.

Our local Apple Silicon build measured **0.98 MiB compressed as tar.xz** and **2.56 MiB** unpacked. Version 0.4.1 is a source-only preview.

[**Download source ZIP**](https://github.com/sontianye/LightDesk/archive/refs/heads/main.zip) · [中文](README.md) · [SSH setup](docs/guide.md#mac-的-ssh-主机按钮) · [Benchmarks](docs/validation-0.4.1.md) · [Apache-2.0](LICENSE)

![Illustration of an Ubuntu session over SSH in a native LightDesk window on macOS](docs/press/lightdesk-en.svg)

Unzip the source and run `make run` in the project directory to try the local demo.

## From a local demo to your own machine

You need macOS 13+, Xcode, Rust 1.89+, Python 3.9+ and Make. If you prefer Git, build and launch with these commands.

```sh
git clone --depth 1 https://github.com/sontianye/LightDesk.git
cd LightDesk
make run
```

1. **Try the native viewer.** Click the display icon in the menu bar and choose **在本机试用原生演示** (local demo). Scroll in an AppKit window with VideoToolbox hardware decoding. The demo needs no second machine, browser, screen recording or accessibility permission. The Mac UI is in Chinese.
2. **Set up SSH once.** Check that you can log in non-interactively from your Mac and that the Ubuntu user has a graphical session open. Follow the [setup commands](docs/guide.md#mac-的-ssh-主机按钮) to install desktop dependencies and two scripts on Ubuntu, then add your SSH alias on the Mac. SSH mode needs no Rust build on Ubuntu.
3. **Click the host button to take control.** Reopen LightDesk after setup. Start at 1080p60. On X11, choose **Mac 输入** to compose Chinese locally or **远端按键** to use the remote keyboard and input method. Wayland requires approval at the host.

To check logs on another host, press **⌘N**. Each window has its own connection and quality settings. **⌘W** closes only the current window. Sessions to the same desktop still share the pointer and clipboard.

**Clipboard privacy.** Mac composition and multiline paste temporarily use the remote X11 clipboard. History tools may retain the text. Use remote key events for passwords. [Input details](docs/guide.md#在-ubuntu-上输入中文)

## Pair by invitation over WebRTC

On another Mac choose **测试公网连接 · 合成画面** (pair with a synthetic demo). On Ubuntu, install a C toolchain, CMake, pkg-config and the [desktop dependencies](docs/guide.md#ubuntu-被控端), then run `make build` and `target/release/lightdesk --direct --demo` from the logged-in desktop. Paste the LD2 code into the viewer.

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
