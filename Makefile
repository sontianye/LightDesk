export MACOSX_DEPLOYMENT_TARGET = 13.0
# Do not embed the build account name in Rust diagnostics shipped with previews.
export RUSTFLAGS += --remap-path-prefix=$(HOME)=/builder
APP = dist/LightDesk.app
BIN = target/release/lightdesk

.PHONY: build mac viewer compact test run
build:
	cargo build --locked --release

viewer:
	python3 scripts/viewer.py

.PHONY: source
source:
	python3 scripts/package.py source

mac: build viewer
	python3 scripts/package.py check-mac
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	swift scripts/Icon.swift target/LightDesk.iconset
	iconutil -c icns target/LightDesk.iconset -o $(APP)/Contents/Resources/LightDesk.icns
	cp dist/LightDesk.html $(APP)/Contents/Resources
	cp native/mac/Info.plist $(APP)/Contents
	cp $(BIN) $(APP)/Contents/MacOS/LightDesk
	codesign --force --sign - $(APP)
	codesign --verify --strict $(APP)
	ditto -c -k --norsrc --keepParent $(APP) dist/LightDesk-macOS.zip

run: mac
	open $(APP)
	@echo 'LightDesk → 在本机试用原生演示 (menu bar → local demo)'

# Optional archive for Apple Silicon. XZ 5.4+ supports the ARM64 filter.
compact: mac
	COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel --no-xattrs -cf target/LightDesk.tar -C dist LightDesk.app
	xz --stdout --arm64 --lzma2=preset=9e,lc=2,lp=2 target/LightDesk.tar > dist/LightDesk-macOS.tar.xz
	tar -tf dist/LightDesk-macOS.tar.xz >/dev/null

test:
	cargo test --locked
	cargo clippy --all-targets --locked -- -D warnings
	cargo fmt --check
	node --check web/app.js
	node --check web/detail.js
	node --check web/direct.js
	PYTHONDONTWRITEBYTECODE=1 python3 tests/linux.py
	python3 tests/package.py

.PHONY: ios ios-project
ios:
	IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --locked --lib --target aarch64-apple-ios --release
	xcodebuild -project native/ios/LightDesk.xcodeproj -target LightDesk -configuration Release -sdk iphoneos SYMROOT="$(CURDIR)/target/ios" OBJROOT="$(CURDIR)/target/ios/Objects" CODE_SIGNING_ALLOWED=NO build
	mkdir -p dist
	xcrun strip -x -S target/ios/Release-iphoneos/LightDesk.app/LightDesk
	ditto -c -k --norsrc --keepParent target/ios/Release-iphoneos/LightDesk.app dist/LightDesk-iOS-unsigned.zip

ios-project: ios
	python3 scripts/package.py ios

.PHONY: x11-test mac-test
x11-test:
	env -u WAYLAND_DISPLAY XDG_SESSION_TYPE=x11 LIGHTDESK_TEST_XVFB=1 \
	  xvfb-run -n 97 -s "-screen 0 1280x720x24 -nolisten tcp" /usr/bin/python3 tests/linux.py

mac-test: scroll-test
	swiftc -O tests/TextInputTest.swift native/mac/Surface.swift native/mac/TextSheet.swift -o target/text-test
	target/text-test
	cargo build --locked
	target/debug/lightdesk --native-probe --windows
	target/debug/lightdesk --native-probe --window
	LIGHTDESK_DEMO=read target/debug/lightdesk --native-probe --window

.PHONY: windows android scroll-test
windows:
	bash scripts/windows.sh
android:
	bash scripts/android.sh
scroll-test:
	mkdir -p target
	swiftc -O tests/ScrollTest.swift native/mac/ScrollEncoder.swift native/apple/Scroll.swift -o target/scroll-test
	target/scroll-test
