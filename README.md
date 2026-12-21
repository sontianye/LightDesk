# LightDesk

**在 Mac 上，像开两个终端一样，打开两台远程电脑。**

[**下载源码 ZIP**](https://github.com/sontianye/LightDesk/archive/refs/heads/main.zip)　·　[English](README.en.md)　·　[连接 Ubuntu](docs/guide.md#mac-的-ssh-主机按钮)　·　[性能实测](docs/validation-0.4.1.md)　·　[Apache-2.0](LICENSE)

![操作示意。按 ⌘N 在另一台机器上查看测试，⌘W 关掉它，第一台的编辑器保持打开。](docs/press/multi-window.gif)

开发机上正改着代码，构建机上刚跑完测试。按 **⌘N** 选第二台主机，看完日志 **⌘W**，第一台的编辑器还在原处。每个窗口都有自己的连接、画质和输入状态。

- **沿用已有 SSH 配置**　用主机别名、密钥和跳板机连接 Ubuntu。在 X11 上可以用 Mac 拼音选词，也可以直接把按键交给远端。
- **也能用连接码**　和另一台 Mac 或 Ubuntu 尝试 WebRTC 直连，无需额外安装 VPN。网络限制见下表。
- **轻量原生窗口**　Rust 负责传输，AppKit 和 VideoToolbox 负责窗口与视频。Apple 芯片版实测精简压缩包 **0.98 MiB**。

## 在自己的 Mac 上试试

**0.4.1 源码预览版** · 当前下载提供源码。准备 macOS 13+、Xcode、Rust 1.89+、Python 3.9+ 和 Make。下载 ZIP 解压后进入项目目录执行 `make run`，也可以直接用 Git。

```sh
git clone --depth 1 https://github.com/sontianye/LightDesk.git
cd LightDesk
make run
```

点菜单栏的显示器图标，连续两次选择 **在本机试用原生演示**。两路画面都在本机生成，不需要第二台电脑、录屏或辅助功能权限。试试移动指针、滚动，再关闭其中一个窗口。上图是双机工作场景的示意动画，应用内演示使用合成测试画面。

准备连真机时，按 ⌘N，选择[已配置的 SSH 主机](docs/guide.md#mac-的-ssh-主机按钮)或粘贴另一台机器的 LD2 连接码。使用连接码时，建议先从仅查看模式开始。

**持有连接码的人在共享期间可以重连。** 请在主机端「停止并撤销授权」。SSH 快捷按钮使用已有的登录权限，点主机名就会请求控制。详见[安全与隐私](SECURITY.md)。

## 适合哪些机器

| 平台 | 可以做什么 | 当前边界 |
| --- | --- | --- |
| macOS 13+ | 控制端和被控端。原生窗口、快捷键、硬件编解码 | 本轮在 Apple 芯片上测试。一个 LD2 被控进程只接一条活动会话 |
| Ubuntu | GTK 控制端，X11 或 Wayland 被控端 | Mac → Ubuntu 的 SSH 路径支持 H.264，最高选 4K。Mac 输入法与多行发送需要 X11。Wayland 需要现场授权 |
| iPhone、iPad、Android、Windows | 原生控制端 | 有构建记录，仍缺真机验收。Windows 仅 H.264 |
| 浏览器 | 单文件兼容控制端 | 可自备 TURN。日常使用原生客户端无需浏览器 |

连接码模式不要求安装 VPN。默认信令使用公共测试服务，原生客户端没有中继兜底，严格 NAT 或 UDP 受限时可能连不上。SSH 模式要求目标已经可达。多窗口适合连接不同主机，重复连接同一 SSH 桌面仍会共享指针与剪贴板。

## 轻到什么程度，滚动有多快

Apple 芯片版 **tar.xz 压缩包 0.98 MiB**，应用内文件合计约 2.56 MiB。下面两档分别测试。Mac 主机和 Apple 客户端能在整幅内容垂直滚动时复用前一帧，只传新露出的像素行。画面局部变化、对不上或队列拥塞时会回到视频传输。

| 单路合成代码滚动 | 三次显示提交帧率的中位数 |
| --- | ---: |
| 5120 × 2880，目标 60 FPS | **59.89 FPS** |
| 2560 × 1440，目标 120 FPS | **119.77 FPS** |

Apple M3 Pro，同机 WebRTC 回环，H.265 底图与增量行，离屏统计。未测 5K120、两路同时满帧或跨公网成功率。真实采集、网络和物理刷新会影响体验。[每次运行的原始记录与复测命令](docs/validation-0.4.1.md)

## 从哪里读代码

- [Rust 会话](src/client.rs)处理 WebRTC 收发。[平台工作进程](src/stream.rs)负责采集和输入。视频与键鼠事件分开处理。
- [Mac 多窗口](native/mac/Viewer.swift)、[输入法](native/mac/Surface.swift)和[Ubuntu 工作进程](native/linux.py)负责桌面交互。
- [滚动检测](native/mac/ScrollEncoder.swift)和[接收端重建](native/apple/Scroll.swift)配有[逐字节测试](tests/ScrollTest.swift)。

运行 `make test` 检查核心和打包规则，`make mac-test` 验证原生窗口，`make source` 生成可独立展开的源码包。更多平台见[构建指南](docs/guide.md#代码和复测)。

[参与开发](CONTRIBUTING.md) · [报告问题](https://github.com/sontianye/LightDesk/issues/new/choose) · [更新记录](CHANGELOG.md) · [依赖核对](docs/dependencies.md) · [发布清单](docs/release.md)
