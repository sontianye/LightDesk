#!/bin/bash
# Link the Rust static library with the Windows SDK (MinGW).
set -eu
cargo build --locked --target x86_64-pc-windows-gnu --lib --release
mkdir -p dist
"${CXX:-x86_64-w64-mingw32-g++}" -std=c++17 -Os -static -fno-exceptions -fno-rtti -Wl,--subsystem,windows -s -I native/apple native/windows/Desk.cpp target/x86_64-pc-windows-gnu/release/liblightdesk_mobile.a -o target/LightDesk-Windows.exe -lmfplat -ld3d9 -lgdi32 -lole32 -luuid -lws2_32 -luserenv -lbcrypt -lntdll -ladvapi32 -lcrypt32 -lwinmm -lsecur32 -liphlpapi
cp target/LightDesk-Windows.exe dist/
