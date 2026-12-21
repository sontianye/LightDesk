# LightDesk 使用与构建指南

[项目首页](../README.md) · [English](../README.en.md) · [安全说明](../SECURITY.md)

## 用 Mac 连接

在 macOS 13 及以上下载[通用 DMG](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-universal.dmg)，把 LightDesk 拖入「应用程序」后打开。这个预览版只做了本地签名，未经 Apple 公证，系统可能拦截。请先核对下载来源和校验值，参阅 [Apple 的说明](https://support.apple.com/zh-cn/102445)。App 常驻菜单栏，退出前请停止仍在运行的共享。

1. 在控制端打开 LightDesk，点菜单栏的显示器图标，选「在本机试用原生演示」。画面完全合成，不需要网络、录屏或控制权限。点「断开」返回连接窗口。
2. 在被控 Mac 上打开 LightDesk，选择「测试公网连接 · 合成画面」，复制弹出的 `LD2-` 连接码。被控 Ubuntu 的启动方法见下文。
3. 在控制端选「连接远程桌面…」，粘贴连接码，选画质并连接。用鼠标移动画面上的蓝点、滚动或发送中文。完成后在被控端选「停止并撤销授权」。
4. 真实桌面需在被控 Mac 上主动选择「共享主屏幕 · 仅查看」或「共享主屏幕 · 允许控制」。首次要在「系统设置 → 隐私与安全性」中允许屏幕录制，允许控制还需辅助功能权限。按提示重启，再用新码连接。保持主机已登录、唤醒、联网。

**同时连接多台机器**　在任一 LightDesk 主窗口按 ⌘N，或在菜单栏再选一次「连接远程桌面…」。每个窗口分别选主机、分辨率和帧率。菜单中可切回已有窗口。⌘W 只关闭当前窗口，退出 App 会结束所有窗口。⌘N 和 ⌘W 留给本机。一个 LD2 主机进程只接受一个活动会话。同一 SSH 桌面共享鼠标、键盘和剪贴板，多开请连接不同主机。

**持码者在共享期间可重连。** 收起二维码或关闭控制端不会撤销授权。请通过可信渠道传码，不要公开，也不要在同一台 Mac 上控制自己的真实桌面。主机停止后再次启动会生成新码。

通用 DMG 同时支持 Apple 芯片和 Intel。Apple 芯片也可以下载精简包，用 `tar -xf LightDesk-0.4.1-macOS-arm64.tar.xz` 解包。启动应用不会自动共享。原生窗口通过 VideoToolbox 硬件解码，显示队列最多暂存一张待提交的图。网络线程独立收发，鼠标移动事件只保留最新位置。成功出画后意外断线时会尝试重连，最多四次。点取消或关闭窗口即可结束。

### Mac 的 SSH 主机按钮

配置了主机快捷方式的 Mac 版本在启动时显示连接窗口。选择画质后直接点主机名即可，连接码输入框可留空。此路径用系统 SSH 同时传输 H.264 和键鼠事件，沿用现有的主机密钥校验、身份验证和跳板配置，需要 Mac 当前能通过 SSH 访问目标。默认 1080p60，最大 4K，图像不会超过源桌面尺寸。关闭窗口或点击「断开」即可结束本次共享。这个入口没有开机服务，不通过公共信令配对。

先[安装 Ubuntu 预览版](#安装-ubuntu-预览版)。在已登录 Ubuntu 图形桌面的用户下执行以下两行，给 SSH 会话添加入口。遇到已有文件请先核对原来的指向，命令不会覆盖它。

```sh
mkdir -p "$HOME/.local/bin"
ln -s /usr/lib/lightdesk/ubuntu-host.py "$HOME/.local/bin/lightdesk-session"
```

<details>
<summary>只装 SSH 脚本，跳过完整 DEB</summary>

先安装[桌面依赖](#ubuntu-被控端)。在 Ubuntu 的源码目录执行以下命令，无需编译 Rust。

```sh
(
  set -eu
  root="$HOME/.local/opt/lightdesk/0.4.1"
  mkdir -p "$HOME/.local/bin" "$root"
  install -m 755 scripts/ubuntu-host.py "$root/ubuntu-host.py"
  install -m 644 native/linux.py "$root/linux.py"
  ln -s "$root/ubuntu-host.py" "$HOME/.local/bin/lightdesk-session"
)
```

</details>

Mac 上先用系统 SSH 验证自己信任的主机，配置好非交互登录和主机密钥。下例中的 `studio-linux` 是你自己在 `~/.ssh/config` 中定义的别名。应用强制检查主机密钥，不接收密码或任意 SSH 参数。

```sh
(
  set -eu
  umask 077
  config="$HOME/Library/Application Support/LightDesk/SSHHosts.plist"
  mkdir -p "$(dirname "$config")"
  if [ ! -e "$config" ]; then plutil -create xml1 "$config"; fi
  plutil -insert Studio -string studio-linux "$config"
  plutil -lint "$config"
)
/Applications/LightDesk.app/Contents/MacOS/LightDesk --native-probe 1280 60 h264 --ssh-demo studio-linux
```

最后一行只收合成视频。重新打开 App 后点「Studio」才会连接真实桌面。配置文件是「显示名称 → SSH 别名」字典，保存在应用外。旧个人版若打包过清单，请先把其中的 `Contents/Resources/SSHHosts.plist` 移到上面的路径，保留已有配置且不要提交到仓库。

### 在 Ubuntu 上输入中文

新版 SSH 窗口默认使用「远端按键」。Mac 切到 ABC，点远端输入框，用 Ubuntu 的输入法选词。若只有大写英文字母，先检查远端的 Caps Lock。输入源图标和输入法内部的中英文开关可以处于不同状态。

也可以在工具栏选「Mac 输入」，用 Mac 自己的输入法选词。「发送文字」支持多行、⌘V 粘贴，按 ⌘↩ 或点「发送」提交，每次最多 4096 UTF-8 字节。普通回车用于组词或换行。两个入口均需升级过的 SSH 主机和 X11 桌面，旧会话请重连。

文字通过远端 X11 剪贴板临时粘贴。程序在内存中保存可恢复的格式，完成后尝试恢复，不会把原剪贴板发回 Mac。远端剪贴板历史可能记录发送的文字，密码请用「远端按键」。没有剪贴板管理器时，断开连接可能丢失由进程代管的内容。特殊格式、超过 16 MiB 的快照、焦点变化、禁止粘贴或自定义粘贴快捷键的应用可能导致发送失败。终端里请核对多行内容，换行可能触发命令执行。

## iPhone 和 iPad

[下载页](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1)里的 IPA 已编译，未签名，需要开发者完成签名和设备授权，不能在手机上直接安装。当前暂无 [TestFlight](https://developer.apple.com/testflight/) 邀请。

自行编译请执行下方 `make ios-project`，完整解压 `dist/LightDesk-iOS-project.zip`。打开其中的 `native/ios/LightDesk.xcodeproj`，在签名设置选择自己的 Team 和可用的 Bundle ID，在 iOS / iPadOS 17 以上的 ARM64 真机运行。已带预编译 Rust 静态库，保持目录结构即可。另有`dist/LightDesk-iOS-unsigned.zip`供检查，不能直接安装。未使用个人开发者账号签名，尚无真机结果。

粘贴连接码，选分辨率和帧率。整块画面及黑边都可以作触控板。单指移动，轻点单击，长按后松手为右键，按住后移动可拖动。双指滚动，捏合放大，放大后视野跟随指针。文字按钮调用本机输入法。退到后台会断开，需要重新连接。暂未做外接键盘完整映射。

## Android 手机和平板

在 Android 8.0 及以上的 ARM64 设备上使用[发布版 APK](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Android-arm64.apk)。它使用独立的 LightDesk 发布证书，签名证书 SHA-256 为 `227821db4389b60035bde11b1f146fb08262cfdaef8622967617e729f92626b2`。本地 `make android` 使用测试签名，二者不能互相覆盖升级。公开包尚未上架或在真机验证。

粘贴连接码后选择画质，建议先用 1080p60。MediaCodec 将画面输出到 Surface。5K 需要设备具备对应的 HEVC 解码能力。支持单指指针、轻点、拖动、双指滚动、捏合缩放和文字输入。

## Windows

在[下载页](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1)选择 Windows x64 安装程序，安装完成后从开始菜单打开 LightDesk。安装仅面向当前用户，可在「已安装的应用」中卸载。要免安装，请解压便携 ZIP，运行 `LightDesk.exe`。两种包均未签名，Windows 可能提示未知发布者。使用 Win32、Media Foundation 的 H.264 解码器和 Direct3D 9。需要系统媒体组件和可显示 NV12 的显卡驱动。可选 1440p120 或最高 4K60，未实现 HEVC。解码加速取决于系统，尚未验证实际帧率。

## 安装 Ubuntu 预览版

在 Ubuntu 上运行 `dpkg --print-architecture` 查看架构。下载 [AMD64 · Ubuntu 22.04+](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/lightdesk_0.4.1_amd64.deb) 或 [ARM64 · Ubuntu 24.04+](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/lightdesk_0.4.1_arm64.deb)。在下载目录执行安装命令，APT 会处理依赖。包内没有开机服务，安装后不会自动共享。

```sh
sudo apt install "./lightdesk_0.4.1_$(dpkg --print-architecture).deb"
```

- **从 Mac 通过 SSH 访问**　回到 [SSH 主机按钮](#mac-的-ssh-主机按钮)，用桌面用户创建链接。不需要启动 LD2。
- **控制另一台机器**　在应用菜单里打开 LightDesk 或执行 `lightdesk-viewer`，粘贴另一台机器的 LD2 连接码。
- **让另一台机器连接**　在登录桌面的普通用户终端运行 `lightdesk --direct --demo`，先试合成画面。用 Ctrl+C 停止。真实共享使用 `lightdesk --direct --share`，需要允许控制时再加 `--control`。请阅读[连接限制](#连接路径与限制)。
- **卸载**　先关闭窗口、停止共享，再执行 `sudo apt remove lightdesk`。如果曾手动添加 SSH 链接，确认它仍指向 `/usr/lib/lightdesk/ubuntu-host.py` 后再删除该链接。

以下 Ubuntu 编译和手工安装命令供从源码构建时使用，安装 DEB 的用户可以跳过。

## Ubuntu 构建环境

从源码构建控制端或 LD2 被控端，先安装 Rust 1.89+、Python 3.9+ 和以下编译工具。仅使用 SSH 工作进程时可以跳过编译，在「Ubuntu 被控端」中安装桌面依赖即可。

```sh
sudo apt install build-essential cmake pkg-config python3
rustc --version
cargo --version
```

## Ubuntu 原生控制端

在 Ubuntu 上执行 `make build`，再执行 `cp native/viewer.py target/release/`，进入 `target/release` 目录。系统 Python 启动 GTK 3 窗口，GStreamer 自动选择解码器。建议 Ubuntu 22.04 或以上。以桌面用户运行下列命令，只有安装依赖时需要管理员权限。

```sh
sudo apt install python3-gi gir1.2-gtk-3.0 gir1.2-gstreamer-1.0 \
  gir1.2-gst-plugins-base-1.0 gstreamer1.0-gtk3 gstreamer1.0-plugins-base \
  gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav
./viewer.py
```

## 网页兼容版

临时使用可打开`make viewer` 生成的 `dist/LightDesk.html`。Mac 菜单也有「打开网页兼容版」。桌面 Chromium 支持直接打开这个文件。手机的文件预览若不执行脚本，可将这一个文件放在自己信任的静态 HTTPS 站点，连接码只填在控制端。没有预设托管站点。网页可选择直触或触控板，支持可取消的自动重连、恢复缩放及自备 TURN。见[触控板预览](mobile-390.png)。

## Ubuntu 被控端

在 Ubuntu 上用 `make build viewer` 构建后，进入 `target/release` 目录，在有图形桌面的已登录用户终端中运行。首次装系统依赖需要管理员权限，运行 LightDesk 请使用普通用户。

```sh
sudo apt install python3-gi python3-xlib python3-dbus gir1.2-gtk-3.0 gir1.2-gstreamer-1.0 \
  gir1.2-gst-plugins-base-1.0 gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
  gstreamer1.0-plugins-ugly gstreamer1.0-x
./lightdesk --direct --demo
```

在原生控制端或 `dist/LightDesk.html` 输入终端显示的连接码，演示使用 720p 合成视频。按 Ctrl+C 停止，再按需要运行以下一条命令。

```sh
./lightdesk --direct --share             # 仅查看
./lightdesk --direct --share --control   # 允许控制
```

- X11 使用 XTest，采集整个 X 根窗口，多屏时可能横跨多个显示器。Wayland 需要桌面提供 RemoteDesktop、ScreenCast 门户和 PipeWire，另装 `gstreamer1.0-pipewire` 与桌面对应的门户后端。需在现场选择屏幕并授权，无法保证离开后能在 Wayland 上重新授权。Ubuntu 上需要离开后重复连接时，优先在已登录的 Xorg 会话验证。
- 默认使用 x264 软件低延迟模式。显卡驱动和 GStreamer 插件支持时，可在命令前指定 `LIGHTDESK_ENCODER=va` 或 `LIGHTDESK_ENCODER=nv`，分别使用 [VA](https://gstreamer.freedesktop.org/documentation/va/vah264enc.html) 或 [NVENC](https://gstreamer.freedesktop.org/documentation/nvcodec/nvh264enc.html)。这两种模式还需要 `gstreamer1.0-plugins-bad` 中的 H.264 解析器及相应硬件插件。目前没有在对应 GPU 上验证，失败时去掉环境变量。
- Linux 当前输出 H.264，最高选择 4K。终端关闭或按 Ctrl+C 后共享停止。

## 操作与画质

| 用途 | 建议 |
| --- | --- |
| 低延迟编辑 | 先在 Mac 上试 1440p、120 FPS、自动编码。带宽或散热有限时改成 60 FPS。根据丢帧或丢包情况自动调整目标码率 |
| 小字和多窗口 | 先试 4K60。5K 要求 Mac 主机和接收端均支持 H.265，可从 30 FPS 开始。真实画面不超过源屏分辨率 |
| 看静止文字 | Mac 主机静止约 240 毫秒后补关键帧。控制端在视频停下约 550 毫秒后请求 PNG，超过 1.5 MiB 就继续显示视频。滚动或新画面到达时撤掉静帧。PNG 基于采集的像素，不恢复缩放或色度采样丢失的细节 |
| Mac 窗口 | 绿钮全屏，捏合缩放，放大后按 Option 滚动平移。「适应窗口」复位。点击画面后转发鼠标和键盘，⌘N 新建连接、⌘W 关窗。控制 Linux 时 Command 映射为 Control |
| 中文 | 推荐 SSH 窗口的「远端按键」或「Mac 输入」。新版 SSH「发送文字」限 4096 UTF-8 字节。原版 LD2 连接 Mac 时限 1024 字符，连接 Linux 时限 128 字符 |
| 网页 | 「传输设置」可关闭高清静帧和自动重连。浏览器保留的快捷键可能无法传递。状态栏的毫秒数是控制通道往返时间，不含编解码、刷新和应用响应 |

Mac 和 iOS 根据屏幕最大刷新率选择默认帧率。帧率选项是上限。Mac 主机对支持增量滚动的 Apple 原生客户端在 4K 及以上或 120 FPS 档尝试重用前帧。仅在全宽纵向平移且保留区域的亮度、色度数据均匹配时传输新露出的行，允许固定页眉和页脚。发生编辑、局部窗口滚动、奇数像素位移、队列拥塞等情况时回退视频。底图仍有视频压缩损失。合成画面测试见[0.4.0 记录](validation.md)。真实桌面采集和两地网络仍需实测。

## 连接路径与限制

- 公网模式下，主机和原生控制端主动连接 [EMQX 公共测试服务](https://www.emqx.com/en/mqtt/public-mqtt5-broker) 的 MQTT/TLS 8883，浏览器用 WSS 8084 交换会话描述。主机没有开放 HTTP 控制端口。每次共享生成 256 位随机密钥，双方用 AES-GCM 保护协商内容。连接码不上传。公共服务可见连接地址、主题标识、时间、消息长度与密文，其他订阅者也能看到公开主题中的消息。没有可用性保证，敏感或生产场景请先改用受控的信令服务。
- Cloudflare 和 Google 的 STUN 服务用于发现 IPv4 和 IPv6 UDP 映射。原生端并行启动地址发现与信令连接。首次请求迟迟未获应答时，原生端和网页端会重发一次，主机复用同一请求的应答。视频和控制通过 WebRTC 传输，信令服务不承载这些数据。网页顶栏「本地直连」表示双方使用 host 地址，「ICE 直连」表示有映射或探测得到的地址。这些标签只说明候选类型，无法证明跨越了两个公网。选中的路径含 relay 才标「中继」。
- 连接码验证超时请检查主机、信令可达性及两端时钟。协商请求时间允许相差 120 秒。主机仅接受一个会话，失去心跳约 3 秒时释放按键和拖动，约 12 秒结束会话。失焦时控制端也会尝试释放按键。
- 遇到严格 NAT 或 UDP 限制时，直连可能失败。原生端目前只尝试直连。网页兼容版可在「传输设置」里填入自己的 [TURN 服务](https://webrtc.org/getting-started/turn-server)地址、用户名和临时凭据，浏览器会把中继加入候选。默认不提供中继。主机仍需可达的 UDP 路径。
- 仍支持本机 `./lightdesk --demo` 和可选私网 `./lightdesk --bind "$(tailscale ip -4)" --share`。这两种模式使用终端打印的私密链接，HTTP 只应在回环或可信隧道内使用。请核对私网地址，勿把 HTTP 端口转发到公网。
- 当前面向已登录桌面，不含开机服务、锁屏解锁、睡眠唤醒、音频、文件传输或多人协作。

## 代码和复测

先下载[源码](https://github.com/sontianye/LightDesk/archive/refs/tags/v0.4.1.zip)，在解压后的项目目录执行。Mac 本机构建需要 Xcode、Rust 1.89+、Python 3.9+ 和 Make，可用 `make run` 构建并启动应用。

```sh
make build                # Rust 1.89+，依赖锁定在 Cargo.lock
make mac                  # Mac ZIP，需要 Xcode、Swift 和命令行工具
make compact              # 同时打包 Apple 芯片版 tar.xz，需要 xz 5.4+
rustup target add aarch64-apple-ios
make ios-project          # Xcode 和 iPhoneOS SDK，生成未签名真机应用及带预编译静态库的工程
rustup target add x86_64-pc-windows-gnu aarch64-linux-android
make windows              # MinGW-w64，默认用 x86_64-w64-mingw32-g++
make android              # JDK 21、zip、Android SDK 35 和 NDK r27c，见下方环境变量
make source               # 校验相对链接并输出源码包
make x11-test             # Ubuntu 的隔离 X11 回归，需 xvfb、xauth 和被控端依赖
make mac-test             # 双窗口、文字输入、布局、静帧和滚动回归（本机图形会话）
make scroll-test          # NV12 增量重建逐字节验证，需 macOS 和 Swift
make viewer               # 只生成独立的 HTML 控制端
make test                 # Rust 单测、Clippy、格式、JS 语法和 Python 测试
cargo build               # 后续测试默认使用 target/debug/lightdesk
target/debug/lightdesk --native-probe --windows
# 可选，仅在两台已配置 SSH 的 Ubuntu 上运行合成演示
target/debug/lightdesk --native-probe --windows --ssh-demo studio-linux build-linux
target/debug/lightdesk --native-probe --window
LIGHTDESK_DEMO=read target/debug/lightdesk --native-probe --window
python3 tests/receiver.py # Mac 合成画面经接收管道交给 FFmpeg，检测指针像素
python3 tests/receiver.py target/debug/lightdesk --scroll  # 两档各 30 秒传输、刷新及间隔测试
python3 tests/native.py   # Mac 原生滚动和指针
DIRECT=1 python3 tests/native.py  # 需联网，使用公开信令，只传合成画面
node tests/mobile.cjs
node tests/detail.cjs
node tests/recovery.cjs
CUT_ROUTE=1 node tests/recovery.cjs  # 需联网，切断模拟 UDP 路径
node tests/browser.cjs    # 需要 Playwright 和 Chromium
node tests/quality.cjs    # Mac 本机合成画面，接收端需要 H.265
python3 tests/encoder.py  # Mac 端滚动代码，统计送入 WebRTC 前的编码帧
LIGHTDESK_DEMO=scroll node tests/quality.cjs  # 同一画面，经 WebRTC 传到浏览器
node tests/direct.cjs     # 需联网，使用上述 HTML 和公开信令，只传合成画面
DROP_SIGNAL=1 node tests/direct.cjs  # 丢弃第一次请求，再验证重发
SIMULATE_NAT=1 node tests/direct.cjs
DELAY_MS=20 node tests/direct.cjs  # 模拟双 NAT，每个方向增加 20 毫秒
```

- [Android 脚本](../scripts/android.sh)读取 `ANDROID_NDK`、`ANDROID_PLATFORM` 和 `ANDROID_BUILD_TOOLS`，分别指向 NDK 根目录、包含 android.jar 的平台目录和包含 d8 的构建工具目录。默认构建主机是 macOS，Linux 主机设置 `NDK_HOST=linux-x86_64`。测试密钥在 `target/android/preview.p12`，清理后重新生成的签名无法覆盖旧安装，请勿用于商店发行。
- 在 Ubuntu 上运行 `make build viewer`，将 `target/release/lightdesk`、`native/viewer.py` 和 `dist/LightDesk.html` 放到同一目录。启动控制端按上面的说明安装依赖。
- [公网配对](../src/direct.rs)负责邀请、验证和会话管理。[信令传输](../src/broker.rs)和[地址发现](../src/ice.rs)独立于媒体循环。
- [连接管理](../src/main.rs)处理页面、邀请密钥和单会话限制。[WebRTC](../src/peer.rs)负责视频、心跳、关键帧请求与控制消息。[工作进程](../src/stream.rs)使用带长度的 Annex B 流和逐行 JSON，首个控制端建立数据通道后才启动。
- [Mac 采集](../native/mac/Worker.swift)和[硬编](../native/mac/Encoder.swift)使用系统框架，[Ubuntu 采集](../native/linux.py)通过 GStreamer 输出视频。[Mac 窗口](../native/mac/Viewer.swift)和[iOS 界面](../native/ios/App.swift)共用[原生接收端](../src/client.rs)、[硬解](../native/apple/Decoder.swift)与[显示层](../native/apple/Display.swift)。另有[静态网页](../web/index.html)，无运行时包管理器、外链字体或统计服务。
- [测试记录](validation.md)区分浏览器回放与[早期编解码实验](benchmarks.md)。后者不包含 WebRTC。
