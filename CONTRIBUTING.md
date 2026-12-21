# Contributing · 参与开发

欢迎用中文或英文提 Issue 和 PR。请先用合成桌面复现问题，并阅读[安全说明](SECURITY.md)。如果是适配新平台，建议先开 Issue 讨论测试设备和范围。

Issues and pull requests in English or Chinese are welcome. For a new platform, start with a short issue about the hardware and test coverage you can provide. Please read the [security policy](SECURITY.md) first.

LightDesk uses the [Apache License 2.0](LICENSE). Please submit only contributions you have the right to share under those terms.

## Local checks

Use Rust 1.89+ with rustfmt and Clippy, Python 3.9+, Node.js and Make. macOS builds need Xcode and Swift. Linux builds need a C toolchain, CMake and pkg-config. CI targets Rust 1.93.1.

```sh
make test            # Rust, lint, JS syntax, input and archive tests
make source          # package from a clean checkout and check local Markdown links
make x11-test        # Ubuntu with Xvfb, xauth and GStreamer installed
make mac-test        # macOS only, graphical session, synthetic sources
```

The optional X11 test in `tests/linux.py` injects input. Run it only on its own disposable Xvfb server. Never point it at a logged-in desktop. Public signaling tests are opt-in. See the [build matrix and test commands](docs/guide.md#代码和复测).

## A useful change

- Keep UI and codecs in the platform layer. Keep invitation, transport and session logic in Rust. Reuse the [wire format](src/stream.rs) or document compatibility and failure behavior.
- Reproduce the issue before changing code. Add a regression test and keep unrelated formatting out of the diff. Check both control and view-only paths when changing input.
- Include OS, chip, resolution, codec and connection mode with any performance comparison. Use the same scene, duration and build profile on both sides. Separate decode, display submission and physical display measurements.
- Remove names, host aliases, network addresses, invitations, clipboard data and private paths. Report vulnerabilities [privately](SECURITY.md).
