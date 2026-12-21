#!/bin/bash
# Run from a clean Ubuntu checkout after make build. No maintainer scripts or daemon.
set -euo pipefail
version=$(sed -n 's/^version = "\([0-9.]*\)"$/\1/p' Cargo.toml)
arch=$(dpkg --print-architecture)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root="$work/debian/lightdesk"
lib="$root/usr/lib/lightdesk"
share="$root/usr/share"
mkdir -p "$root"/{DEBIAN,usr/bin} "$lib" "$share"/{applications,pixmaps,doc/lightdesk}
install -m 755 target/release/lightdesk native/viewer.py scripts/ubuntu-host.py "$lib/"
install -m 644 native/linux.py "$lib/"
ln -s ../lib/lightdesk/lightdesk "$root/usr/bin/lightdesk"
ln -s ../lib/lightdesk/viewer.py "$root/usr/bin/lightdesk-viewer"
install -m 644 native/ios/Icon180.png "$share/pixmaps/lightdesk.png"
install -m 644 LICENSE "$share/doc/lightdesk/copyright"
install -m 644 NOTICE "$share/doc/lightdesk/"
target=$(rustc -vV | sed -n 's/^host: //p')
python3 scripts/notices.py "$target"
gzip -n -9 -c "dist/notices/$target.txt" > "$share/doc/lightdesk/dependencies.txt.gz"
cat > "$share/applications/lightdesk.desktop" <<'EOF'
[Desktop Entry]
Name=LightDesk
Type=Application
Exec=lightdesk-viewer
Icon=lightdesk
Categories=Network;RemoteAccess;
Terminal=false
EOF

printf 'Source: lightdesk\n\nPackage: lightdesk\nArchitecture: any\n' > "$work/debian/control"
deps=$(cd "$work" && dpkg-shlibdeps -O debian/lightdesk/usr/lib/lightdesk/lightdesk)
cat > "$root/DEBIAN/control" <<EOF
Package: lightdesk
Version: $version
Section: net
Priority: optional
Architecture: $arch
Maintainer: LightDesk <162393000+sontianye@users.noreply.github.com>
Homepage: https://github.com/sontianye/LightDesk
Depends: ${deps#shlibs:Depends=}, python3 (>= 3.9), python3-gi, python3-xlib, python3-dbus,
 gir1.2-gtk-3.0, gir1.2-gstreamer-1.0, gir1.2-gst-plugins-base-1.0,
 gstreamer1.0-gtk3, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good,
 gstreamer1.0-plugins-bad, gstreamer1.0-plugins-ugly, gstreamer1.0-x, gstreamer1.0-libav
Recommends: gstreamer1.0-pipewire, xdg-desktop-portal
Description: LightDesk remote desktop viewer and host
 Includes the GTK viewer, command-line host and optional SSH worker.
EOF
mkdir -p dist
dpkg-deb --root-owner-group --build "$root" "dist/lightdesk_${version}_${arch}.deb"
