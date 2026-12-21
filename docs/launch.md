# LightDesk 发布素材

[中文封面](press/lightdesk-zh.svg) · [English cover](press/lightdesk-en.svg) · [数据出处](validation-0.4.1.md)

[项目主页](https://github.com/sontianye/LightDesk) · [下载源码 ZIP](https://github.com/sontianye/LightDesk/archive/refs/heads/main.zip) · [English](../README.en.md)

两张图均为 1280 × 640 的操作示意图，主机名与编辑器内容均为虚构。

## 仓库简介

中文　给开发者的轻量原生远程桌面。Mac 多窗口同时连接多台机器，支持 WebRTC 直连和已有 SSH 配置。

English　A small native remote desktop for developers. Open multiple sessions on macOS, pair over WebRTC or connect to Ubuntu through existing SSH aliases.

Topics　`remote-desktop` `rust` `swift` `macos` `ubuntu` `webrtc` `ssh` `videotoolbox`

## V2EX / 技术社区

**我做了一个原生远程桌面，让一台 Mac 同时连两台 Ubuntu**

在家写代码，我经常得在两台机器之间切换。一边要看编辑器，另一边要盯着构建日志。切过去再切回来时，上一行刚好滚出了屏幕。

所以我给 LightDesk 做了多窗口。按 ⌘N 选第二台机器，两边各设画质。测试跑完了，⌘W 关掉那一个，编辑器还在。用 Ubuntu 写中文时，也能在 Mac 上先选好词再发送。

另一个让我花时间的地方是滚动。假如屏幕上的代码只是整体往上移动了一点，上一帧的大部分像素还可以用。LightDesk 会核对保留区域，只传新露出来的行。对不上时就发视频。对彩色 IDE、固定侧栏和局部滚动，我还想收集更多真实场景。

Apple 芯片版精简压缩包约 0.98 MiB。M3 Pro 同机合成代码滚动，5K60 和 1440p120 两档分开测，三次离屏提交帧率的中位数分别是 59.89 和 119.77 FPS。测试方法和原始记录都在仓库里。真实跨网体验还要看两端网络、采集和显示器。

如果你也用 Mac 连开发机，可以先从菜单栏开两次「在本机试用原生演示」。我想听听你的体验。哪种编辑器布局让你觉得滚动变慢了？在两台机器之间切换时，哪个快捷键最容易按错？反馈请用示例内容，别贴连接码或真实桌面。

## 短帖

**一台 Mac，同时连两台。**

左边写代码，右边看测试。⌘N 多开一个远程窗口，⌘W 只关当前连接。LightDesk 支持原生 Mac 窗口和 Ubuntu 中文输入，Apple 芯片版精简压缩包约 0.98 MiB。先从菜单栏开两次本机演示就能试，不用分享自己的桌面。

## Show HN

**Show HN: LightDesk – A small native remote desktop for working across machines**

I wanted my editor on one remote machine and a live build log on another. In LightDesk, I can open a second Mac window with Cmd-N and close it without disturbing the first session. The Apple Silicon tar.xz is about 0.98 MiB.

One optimization came from watching code scroll. When the retained rows match, the Apple path reuses pixels from the previous frame and sends the exposed rows. It falls back to video when the content changes. The repo includes a synthetic scene, raw measurements and the conditions that break the optimization.

You can try two local demos from the menu bar without granting screen capture access. The UI is in Chinese, with an English quick start. I’d especially like to hear which editor layouts defeat the scroll optimization, and where you find window switching awkward. Please use synthetic examples and keep pairing codes private.
