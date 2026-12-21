# LightDesk 发布素材

[项目主页](https://github.com/sontianye/LightDesk) · [按平台下载](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) · [English](../README.en.md)

[中文封面](press/lightdesk-zh.svg) · [English cover](press/lightdesk-en.svg) · [测试方法和原始数据](validation-0.4.1.md)

## 仓库简介

中文　用 Mac 上现有的 SSH 配置打开 Ubuntu 桌面。沿用主机别名、密钥和跳板机，在原生窗口里操作远程应用。Apple 芯片版应用的精简压缩包约 0.98 MiB。

English　Open your Ubuntu desktop from a native Mac window using the same SSH aliases, keys and jump hosts you use in Terminal. The Apple Silicon app compresses to 0.98 MiB.

Topics　`remote-desktop` `ssh` `macos` `ubuntu` `rust` `swift` `videotoolbox` `webrtc`

## V2EX / 技术社区

**我把 Ubuntu 桌面接到了 Mac 现有的 SSH 配置上，应用压缩后不到 1 MiB**

平时在 Mac 上敲一句 `ssh dev` 就能进开发机。偏偏有些问题得亲眼看一眼。比如办公室那台 Ubuntu 上的 Chrome 还开着，刚才复现的页面错位，回家后想接着调。

我做了 [LightDesk](https://github.com/sontianye/LightDesk)。把 `dev` 配成一个主机按钮，点一下，就能在 Mac 原生窗口里接着用 Ubuntu 上已经打开的浏览器、编辑器和终端。

**视频和键鼠都走同一条 SSH 连接。** Mac 直接调用系统的 SSH 客户端，沿用 `~/.ssh/config` 中的密钥和跳板机配置。Ubuntu 按需启动采集脚本，断开后退出。只用这条路径，无需另开远程桌面端口，也不用配置公共配对服务。

第一次需要在 Ubuntu 上安装 DEB 并为当前用户启用 SSH 脚本，Mac 端添加一次主机别名。前提是 SSH 能非交互登录，Ubuntu 已登录图形桌面。Wayland 还要在现场授权。[配置命令在这里](https://github.com/sontianye/LightDesk/blob/main/docs/guide.md#mac-的-ssh-主机按钮)。

远程写中文时，我喜欢在 Mac 上把拼音打完、选好词，再把汉字发给 Ubuntu。X11 下可以这样做，也能一次发多行文字。这两个功能会临时使用远端剪贴板，输入密码建议切回「远端按键」。

**做得有多小？** 在 Apple 芯片上构建的 0.4.1 版，App 内文件合计约 2.56 MiB，用 `make compact` 生成的 tar.xz 是 1,023,720 字节，约 0.98 MiB。也可以[直接下载通用 DMG](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/LightDesk-0.4.1-macOS-universal.dmg)，拖入「应用程序」后打开。预览版未经 Apple 公证，系统可能拦截。从菜单栏选「在本机试用原生演示」，就能先看看窗口和交互。

**滚动代码时呢？** Ubuntu 经 SSH 传 H.264，默认 1080p60，最高可选 4K。另有一条 Mac 主机到 Apple 客户端的 WebRTC 路径，整页垂直滚动时会复用匹配的像素行。M3 Pro 同机合成代码滚动，两档分别测，5K60 和 1440p120 的离屏提交帧率中位数为 59.89 和 119.77 FPS。[这组数据](https://github.com/sontianye/LightDesk/blob/main/docs/validation-0.4.1.md)仅覆盖 Apple 同机测试，Ubuntu 经 SSH 跨网的效果还要单独测。

如果你日常也用 Mac 连 Ubuntu，我最想听听，在哪个操作上你还会想跑回那台机器前？欢迎用示例内容描述场景，记得隐去主机地址和连接信息。

## 中文短帖

**终端里敲 `ssh dev`，LightDesk 里点 `dev`，接着用 Ubuntu 上开着的 Chrome。**

我把现有的 SSH 别名、密钥和跳板机用在了 Mac 原生远程桌面里。Ubuntu 装一次脚本和依赖，保持图形桌面已登录。X11 下还能用 Mac 输入法选词。

Apple 芯片版 App 的精简压缩包约 0.98 MiB。[下载预览版](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1)，Mac 和 Ubuntu 都不用自己编译。Mac 版尚未公证。

## English short post

Your SSH alias already gets you a shell. LightDesk uses it to open the Ubuntu desktop you left running, right in a native Mac window. Install the Ubuntu scripts and dependencies once. The Apple Silicon app compresses to 0.98 MiB. [Download the preview](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1). The Mac build is not notarized.

## Show HN

**Show HN: LightDesk – Open your Ubuntu desktop on a Mac over SSH**

[github.com/sontianye/LightDesk](https://github.com/sontianye/LightDesk)

I can type `ssh dev` to get a shell on my Ubuntu machine. Sometimes what I need is the browser tab where I reproduced a layout bug before leaving the office. I built LightDesk to get back to that exact session.

The Mac app runs the system SSH client, so it uses my existing keys and jump hosts. One SSH connection carries H.264 video in one direction and keyboard and pointer events in the other. The Ubuntu worker runs for the duration of the session. It needs no extra listening port.

You need a logged-in Ubuntu desktop and working non-interactive SSH access. Install the worker scripts and dependencies once, then map an SSH alias to a button on the Mac. Wayland requires local approval. On X11, I can compose Chinese text with the Mac input method and send the result through the remote clipboard.

The Apple Silicon app totals 2.56 MiB of files and compresses to 0.98 MiB with xz. The [preview](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) includes a universal Mac DMG and Ubuntu packages. The Mac build is not notarized. The [English quick start](https://github.com/sontianye/LightDesk/blob/main/README.en.md) covers installation and a local demo you can try with one Mac. The UI is in Chinese.

Ubuntu over SSH defaults to 1080p60 and offers up to 4K. The 5K60 and 1440p120 figures in the repo come from separate synthetic WebRTC runs on one M3 Pro. That Apple path can reuse unchanged rows as code scrolls. I'd love feedback on how the SSH path feels when scrolling a large diff over a real jump host.
