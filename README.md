# LightDesk

**在 Mac 上，用现有 SSH 打开 Ubuntu 桌面。**

刚在终端编译完，想看看程序在开发机上跑起来的样子？LightDesk 沿用你的 SSH 密钥和跳板机，通过一条 SSH 连接传输画面和键鼠操作，无需额外开放端口。

[**下载 Mac 通用版 · 2.96 MiB**](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-universal.dmg) · [**全部平台**](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) · [English](README.en.md) · [SSH 设置](docs/guide.md#mac-的-ssh-主机按钮) · [测试记录](docs/validation-0.4.1.md) · [Apache-2.0](LICENSE)

![操作示意。点 Mac 上已配置的 SSH 主机按钮，在原生窗口中打开 Ubuntu 桌面。](docs/press/ssh-desktop.gif)

## 下载 0.4.1 预览版

| 平台 | 下载 | 如何开始 |
| --- | --- | --- |
| macOS 13+ | [通用 DMG](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-universal.dmg) · [Apple 芯片精简包 · 0.98 MiB](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-arm64.tar.xz) | 打开 DMG，把 LightDesk 拖入「应用程序」。仅本地签名，未公证，系统可能拦截 |
| Ubuntu | [22.04+ AMD64](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/lightdesk_0.4.1_amd64.deb) · [24.04+ ARM64](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/lightdesk_0.4.1_arm64.deb) | [安装 DEB](docs/guide.md#安装-ubuntu-预览版)，可控制或共享。SSH 需为当前用户启用脚本 |
| Windows x64 | [安装程序](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Windows-x64-Setup.exe) · [便携 ZIP](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Windows-x64.zip) | 安装后打开开始菜单，或解压运行 LightDesk.exe。未签名，需系统媒体组件 |
| Android 8+ ARM64 | [已签名 APK](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-Android-arm64.apk) | 安装后粘贴被控端的 LD2 连接码 |
| iPhone / iPad 17+ | [未签名 IPA](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-iOS-unsigned.ipa) | 仅供开发者签名，无法直接安装。暂无 TestFlight |
| 网页兼容版 | [单文件 HTML](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1.html) | 保存后用桌面 Chromium 打开 |

Windows 和移动端是控制端，尚未完成真机连接测试。下载前可查看[发布说明](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1)和 [SHA-256 清单](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/SHA256SUMS-binaries.txt)。[从源码构建](docs/guide.md#代码和复测)仍然可用。

[Code signing policy](SECURITY.md#code-signing-policy)（代码签名政策） · [Windows 隐私说明](SECURITY.md#windows-privacy-policy)

## 从本机演示到自己的开发机

1. **先试原生窗口。** 点菜单栏的显示器图标，选「在本机试用原生演示」。AppKit 窗口用 VideoToolbox 硬件解码，无需浏览器。演示画面在本机生成，无需第二台电脑、录屏或辅助功能权限。
2. **配置一次 SSH。** 确认 Mac 能通过 SSH 非交互式登录，Ubuntu 用户已登录图形桌面。装好 Ubuntu 包后，按[设置指南](docs/guide.md#mac-的-ssh-主机按钮)创建一个链接，在 Mac 添加已有的 SSH 主机别名。
3. **点主机名开始控制。** 重新打开 LightDesk，点主机按钮，建议先试 1080p60。X11 下选「Mac 输入」就能在本地用拼音选词，选「远端按键」则使用 Ubuntu 输入法。Wayland 需要现场授权。

要同时看另一台机器的日志，按 **⌘N** 新建连接，**⌘W** 只关闭当前窗口。每个窗口独立设置画质。重复连接同一桌面仍会共享指针和剪贴板。

**输入提醒**　Mac 输入法和「发送文字」会临时使用远端剪贴板，历史记录可能保留内容。输入密码请选「远端按键」。[中文输入与多行粘贴](docs/guide.md#在-ubuntu-上输入中文)

## 也能用连接码直连

在另一台 Mac 选择「测试公网连接 · 合成画面」，或按[Ubuntu 被控端指南](docs/guide.md#ubuntu-被控端)生成 LD2 连接码。在控制端粘贴连接码，LightDesk 会尝试通过 WebRTC 直连，无需额外安装 VPN。

共享真实桌面时，建议从「仅查看」开始。**持码者在共享期间可以重连。** 在主机端选择「停止并撤销授权」或结束 Ubuntu 共享进程，才能撤销该码。[安全与隐私](SECURITY.md)

默认信令使用公共测试服务。原生客户端没有中继兜底，严格 NAT 或 UDP 受限时可能连不上。SSH 连接沿用现有网络路径，跳过公共信令。

## 平台支持

| 平台 | 可以做什么 | 当前边界 |
| --- | --- | --- |
| macOS 13+ | 控制端和被控端。原生窗口、快捷键、硬件编解码 | 本轮在 Apple 芯片上测试。一个 LD2 被控进程只接一条活动会话 |
| Ubuntu | GTK 控制端，X11 或 Wayland 被控端 | Mac → Ubuntu 的 SSH 路径支持 H.264，最高选 4K。Mac 输入法与多行发送需要 X11。Wayland 需要现场授权 |
| iPhone、iPad、Android、Windows | 原生控制端 | 有构建记录，仍缺真机验收。Windows 仅 H.264 |
| 浏览器 | 单文件兼容控制端 | 可自备 TURN。日常使用原生客户端无需浏览器 |

## 实测表现

**Mac → Ubuntu，SSH。** 同一个 Mac 进程连两台 Ubuntu，同时收到两路 720p 合成视频。关闭一路后另一路继续播放。另用独立 X11 虚拟屏幕验证了键鼠输入与释放。

**Mac → Mac，WebRTC 同机回环。** 整幅代码纵向滚动时，Apple 客户端可以复用上一帧中匹配的像素行，只接收新露出的部分。匹配失败或队列拥塞时回到视频传输。下表记录这条路径的单路测试。

| 单路合成代码滚动 | 三次显示提交帧率的中位数 |
| --- | ---: |
| 5120 × 2880，目标 60 FPS | **59.89 FPS** |
| 2560 × 1440，目标 120 FPS | **119.77 FPS** |

两档在一台 Apple M3 Pro 上分别测试，使用 H.265 底图与增量行，统计提交到离屏显示层的帧数。结果不含真实桌面采集、跨网传输和物理屏幕刷新。未测 5K120、双路满帧或公网连接成功率。[原始数据与复测命令](docs/validation-0.4.1.md)

## 从哪里读代码

- [Rust 会话](src/client.rs)处理 WebRTC 收发。[平台工作进程](src/stream.rs)负责采集和输入。视频与键鼠事件分开处理。
- [Mac 多窗口](native/mac/Viewer.swift)、[输入法](native/mac/Surface.swift)和[Ubuntu 工作进程](native/linux.py)负责桌面交互。
- [滚动检测](native/mac/ScrollEncoder.swift)和[接收端重建](native/apple/Scroll.swift)配有[逐字节测试](tests/ScrollTest.swift)。

运行 `make test` 检查核心和打包规则，`make mac-test` 验证原生窗口，`make source` 生成可独立展开的源码包。更多平台见[构建指南](docs/guide.md#代码和复测)。

[参与开发](CONTRIBUTING.md) · [报告问题](https://github.com/sontianye/LightDesk/issues/new/choose) · [更新记录](CHANGELOG.md) · [依赖核对](docs/dependencies.md) · [发布清单](docs/release.md)
