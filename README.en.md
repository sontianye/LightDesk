# LightDesk

**Open two remote desktops on your Mac as easily as two terminals.**

[**Download source ZIP**](https://github.com/sontianye/LightDesk/archive/refs/heads/main.zip) · [中文](README.md) · [Benchmarks](docs/validation-0.4.1.md) · [Contributing](CONTRIBUTING.md) · [Apache-2.0](LICENSE)

![Two independent LightDesk windows, one for code and one for tests](docs/press/lightdesk-en.svg)

Keep your editor on the development machine. Press **⌘N** to check a failing test on the build host. Close that window with **⌘W** and carry on editing. Each window has its own session, quality settings and input state.

LightDesk pairs a Rust transport with native Mac windows and hardware video decoding. Connect to Ubuntu using your existing SSH aliases and jump hosts, or try a direct WebRTC connection by invitation. No extra VPN is required for pairing.

## Try two local windows

**0.4.1 source preview.** On macOS 13+ with Xcode, Rust 1.89+, Python 3.9+ and Make, run `make run` in the extracted source directory. Or clone the repository first.

```sh
git clone --depth 1 https://github.com/sontianye/LightDesk.git
cd LightDesk
make run
```

From the display icon in the menu bar, choose **在本机试用原生演示** twice. Both windows play locally generated test frames. No second computer or screen recording permission is required. Move the pointer, scroll, then close one window. The Mac UI is in Chinese. The illustration above shows an example workspace.

- **SSH to Ubuntu.** Set up an existing trusted SSH alias and install the user-local worker using the [setup commands](docs/guide.md#mac-的-ssh-主机按钮). Host buttons start control sessions. H.264 goes up to 4K. The Mac input method and multiline paste require X11 and the updated worker.
- **Pair by code.** On a second Mac, choose **测试公网连接 · 合成画面**. On the viewer, open a new window and paste the LD2 invitation. Stop sharing on the host with **停止并撤销授权** to revoke it. Anyone with the code can reconnect while sharing is active. See [Security](SECURITY.md).
- **Ubuntu host.** Install a C toolchain, CMake, pkg-config and the [desktop dependencies](docs/guide.md#ubuntu-被控端). Run `make build` then `target/release/lightdesk --direct --demo` from the logged-in desktop. Ctrl+C stops the demo.

Mac and Ubuntu can host and view. iOS, iPadOS, Android and Windows have viewer builds pending device validation. Windows uses H.264 only. A standalone HTML viewer is optional. One LD2 host process accepts one active session. Two SSH sessions to the same desktop share the pointer and clipboard.

LD2 uses public test signaling and tries a direct WebRTC path without a VPN. Restrictive networks may block connections. Only the optional web viewer supports user-provided TURN. SSH requires an existing route to the host.

## What we measured

The Apple Silicon tar.xz is **0.98 MiB** compressed. The Mac app files total **2.56 MiB**. The Apple path can reuse matching rows when an entire viewport scrolls vertically and fall back to video when the content diverges.

| Single-stream synthetic scroll | Median frames submitted per second |
| --- | ---: |
| 5120 × 2880 at a 60 FPS target | **59.89** |
| 2560 × 1440 at a 120 FPS target | **119.77** |

Three trials per mode on one M3 Pro using local WebRTC, an H.265 base and scroll updates. We measured offscreen frame submission. These runs did not measure physical refresh, capture of a live desktop, two simultaneous full-rate sessions, 5K120 or WAN connectivity. [Raw runs and reproduction steps](docs/validation-0.4.1.md)

Run `make test` for core checks, `make mac-test` on a Mac with a graphical session, and `make source` to build the source archive. See the [Rust viewer](src/client.rs), [AppKit windows](native/mac/Viewer.swift), [Linux worker](native/linux.py) and [scroll reconstruction](native/apple/Scroll.swift).
