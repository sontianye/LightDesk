# LightDesk 早期可行性实验

这是开发前的实验存档。当前使用方法见[项目说明](../README.md)。

目标是在家通过公网用手机、平板或 Mac 操作 Mac 和 Ubuntu，重点看打字、滚动与小字号代码。本次实验只运行 macOS 本机编解码测试程序。它不抓屏、不开端口、不发送数据，也没有实现远程控制。

## 复测

在装有 Swift 和 macOS SDK 的 Mac 上，从本目录运行以下命令。一次约 30 秒，需要支持相应分辨率的硬件编码和解码。

```sh
swiftc -O CodecProbe.swift ../native/mac/Editor.swift -o ./codec-probe
./codec-probe
```

- 用 CoreText 绘制灰度代码，字号 24 像素，行高 36 像素。画面每帧上下滚动 16 像素，输入为 NV12。通过 VideoToolbox 强制硬件编解码，启用实时模式并禁止帧重排。
- 每个组合预热 1 秒，统计后续 5 秒的 300 个计划帧。最多允许 3 帧同时处理，积压时跳过新的采样时刻。最后等待已提交的帧处理完毕。每秒完成帧数按成功解码帧数除以 5 计算，包含最后排空的帧，不能代表实际均匀显示的帧率。
- `enc` 从提交编码计时到编码回调，`codec` 从提交编码计时到解码回调。P50 是中位数，P95 表示 95% 的成功帧在这个时间内完成。计时不含造帧、桌面采集、网络、触控、显示同步和渲染。
- `target_mbps` 是平均码率设置，`payload_mbps` 是实际编码样本的平均数据量。重复灰度文字比彩色网页、视频和窗口切换更容易压缩。不能据此推断公网所需带宽、图像保真度或手机的性能。

## 两端原型的验证顺序

1. 先在 Mac 上用 ScreenCaptureKit 采集选定的显示器。手机或平板通过浏览器接收 WebRTC 视频。初始配置用 H.264 1440p，双方协商支持时再试 HEVC 4K。采集端跟随可视区域裁剪，放大时重新从原图取像素。始终提供全屏概览和返回入口。
2. 首次在被控机确认配对，区分只查看和允许控制，支持撤销和本机即时断开。先验证已登录的会话。无人值守、睡眠唤醒、系统登录界面和重启后重连都要单独验证。公网优先建立直连，无法直连再用 TURN 中继，在统计中标注实际路径。
3. 把触屏当触控板，支持双指滚动、双指缩放、中文输入法提交与组合键。指针本地绘制，只发送最新绝对位置。点击携带准确坐标，按键和按钮事件可靠有序，失焦或断线时释放按键。网络拥塞时在编码前跳过过时画面。滚动停止后对当前可见区域补发高质量画面。
4. 用相同接收端接入 Ubuntu。Wayland 通过 RemoteDesktop 和 ScreenCast 门户授权，PipeWire 取画面，按桌面环境能力选 EIS 或门户输入接口。确认系统支持的授权持久化方式，单独验证无人值守。X11 需要独立适配。
5. 在实际家庭公网下和 RustDesk 做同机对照。记录直连或中继、往返时延、抖动、丢包、上行峰值、连续滚动时的帧间隔与停下后文字恢复清晰的耗时。用高帧率相机同时拍到按键和屏幕，统计按键到字符出现的中位数与 P95。比较同一字号的彩色代码和中文细笔画，另测静止与滚动时的 CPU、内存和功耗。

相关接口见 [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/minimumframeinterval)、[WebRTC 编码支持](https://developer.mozilla.org/en-US/docs/Web/Media/Guides/Formats/WebRTC_codecs)、[TURN](https://webrtc.org/getting-started/turn-server) 和 [Linux RemoteDesktop 门户](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.RemoteDesktop.html)。

## 本机记录

测试环境为 Apple M3 Pro，macOS 15.7.3，Swift 6.1.2。下表取 [第一轮](run-1.csv) 与 [第二轮](run-2.csv) 结果，延迟为同机编解码总耗时的 P95。测量时未运行浏览器端。

| 分辨率 | 编码 | 每秒完成帧数 | P95 毫秒 |
| --- | --- | ---: | ---: |
| 2560 × 1440 | H.264 | 60 | 22.9–23.0 |
| 2560 × 1440 | HEVC | 60 | 27.3–27.4 |
| 3840 × 2160 | H.264 | 41.0–41.2 | 100.2–100.4 |
| 3840 × 2160 | HEVC | 60 | 25.5–25.8 |
| 5120 × 2880 | HEVC | 45.8 | 69.2–71.3 |

这组设置下，4K HEVC 能跟上每秒 60 帧，5K HEVC 每轮跳过 71 个计划帧。这只说明该测试组合下的取舍，不能作为芯片性能上限。
