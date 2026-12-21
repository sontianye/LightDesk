# LightDesk 0.4.1 · 验证记录

[中文首页](../README.md) · [English](../README.en.md) · [0.4.0 数据](validation.md)

Apple M3 Pro，macOS 15.7.3，Rust 1.93.1，Apple Silicon Release。性能数据取自解压后的精简包。本轮没有录屏，也没有向真实远程桌面发送输入。

## GitHub 预览包验证

预览包使用 [v0.4.1 的源码](https://github.com/sontianye/LightDesk/tree/v0.4.1)，打包工具与下载文档后续在主分支更新。[下载与校验值](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1)

| 附件 | 已验证 | 仍需验证 |
| --- | --- | --- |
| Mac 通用 DMG | 3,108,327 字节。只读挂载，检查双架构签名，在 M3 Pro 上分别以 ARM64 原生和 Rosetta x86_64 跑通 720p60 H.264 合成视频和指针测试 | Intel 真机、Developer ID 签名与 Apple 公证 |
| Mac ARM64 tar.xz | 发布时重建为 1,023,720 字节，解包后与本次 ARM64 构建内容相同，签名校验通过 | 与下方性能测试时的压缩包大小略有差异 |
| Ubuntu AMD64 与 ARM64 | [分别安装](https://github.com/sontianye/LightDesk/actions/runs/50740484421)在 22.04 与 24.04 上，验证命令行、GTK 启动和 Xvfb 测试 | 真实 Wayland 桌面和硬件编码 |
| Windows x64 | [Windows Server 2022](https://github.com/sontianye/LightDesk/actions/runs/50740484421) 静默安装，检查快捷方式与程序散列，卸载后检查残留 | 未签名，未验证真机连接和解码 |
| Android ARM64 | [构建](https://github.com/sontianye/LightDesk/actions/runs/50739874871)后本机签名，v2/v3 验签与 16 KB 对齐检查通过 | 真机安装、输入和解码 |
| iOS / iPadOS 17+ | 检查 IPA 的应用目录、最低系统版本、手机与平板设备声明 | 无签名，不能直接安装，无真机结果 |

## 先看使用场景

| 项目 | 本轮结果 | 测试范围 |
| --- | --- | --- |
| 多窗口 | 720p + 1080p 同时出图，关一路后另一路继续收帧 | 单个 Mac 进程，两个独立本地合成源，调试版 AppKit 离屏窗口 |
| 两台 Ubuntu | SSH 双路 720p 同时出图，断开第一路后另一路继续播放 | 同一调试进程，每台只运行 GStreamer 合成球动画。没有验证双路 4K |
| 键盘与鼠标 | 输入框中 ⌘N、长按防重复、失焦指针、切窗后继承的重复键与修饰键释放检查通过 | 本地事件和测试接收端 |
| 中文与多行 | 拼音预编辑不发包，确认后只提交一次，UTF-8 上限、多行及编辑焦点检查通过 | 本地测试接收端，第三方应用粘贴行为另测 |
| Ubuntu 虚拟屏幕 | X11 编码输出、键鼠注入及释放检查通过 | Xvfb 1280 × 720，合成测试窗口 |
| 解码 | H.264 和 H.265 各 40 帧，指针位置符合预期 | [接收管道与 FFmpeg](receiver-v7.jsonl) |
| 网页兼容端 | 桌面与手机视口回归通过 | 本机 Chromium，手机视口模拟 |

## 单路滚动实测 / Single-stream benchmark

Mac 上用同一进程的两端做 WebRTC 回环。测试源是[合成的灰度代码页](../native/mac/Editor.swift)，每帧全幅纵向移动 16 像素。H.265 发送底图，允许重建匹配的滚动增量。约 1 秒预热后采样约 5 秒。数字是接收端把帧提交给离屏显示层的速率，取每档三次的中位数。

| Target | Run 1 | Run 2 | Run 3 | Median FPS |
| --- | ---: | ---: | ---: | ---: |
| 5120 × 2880 @ 60 | 59.88 | 59.89 | 59.94 | **59.89** |
| 2560 × 1440 @ 120 | 119.72 | 119.78 | 119.77 | **119.77** |

[首轮矩阵](native-v7.jsonl) · [两轮复测](native-repeat-v7.jsonl) · [计时代码](../native/mac/Probe.swift)

另一次 1440p120 合成指针试验，15 次输入到提交画面中检测到指针新位置的中位数 16.62 ms，最大 17.57 ms。没有测量物理鼠标、真实应用响应或物理屏幕延迟。5K 短窗口平均帧率也不能排除偶发卡顿，[上版 30 秒传输测试](validation.md#连续传输与停顿)记录过更长的帧间隔。

The two modes ran separately on one M3 Pro. Each measurement uses about five seconds of synthetic full-width vertical scrolling after a one-second warmup. The numbers count frames submitted to an offscreen layer. Results exclude capture, the physical display, application response and WAN transport. Partial scrolling, color, cursor movement or edits can change the rate of full-frame fallback. These runs do not establish 5K120, dual-session throughput or a public-network success rate.

## 包体积与复测 / Reproduction

Apple Silicon 的 tar.xz 为 1,024,608 字节，ZIP 为 1,468,437 字节。两个压缩包解开后，App 内文件完全一致，逻辑字节合计 2,681,561。两者都通过了 `codesign --verify --strict`。使用本机临时签名，未经公证。不同编译器、签名和压缩器会改变文件大小。

```sh
make test
make mac-test
make compact
tmp=$(mktemp -d)
tar -xf dist/LightDesk-macOS.tar.xz -C "$tmp"
app="$tmp/LightDesk.app/Contents/MacOS/LightDesk"
python3 tests/native.py "$app"
for run in 1 2; do
  LIGHTDESK_DEMO=scroll "$app" --native-probe 5120 60 h265
  LIGHTDESK_DEMO=scroll "$app" --native-probe 2560 120 h265
done
python3 tests/receiver.py "$app"   # FFmpeg on PATH
```

双机复现需两台安装配套脚本且 SSH 已可用的 Ubuntu。在 [SSH 设置](guide.md#mac-的-ssh-主机按钮)完成后，执行 `target/debug/lightdesk --native-probe --windows --ssh-demo studio-linux build-linux`，替换示例别名。请勿上传含个人配置和地址的原始终端日志。

其他平台的[上版构建记录](validation.md#平台验证边界)不代表本版真机实测。当前没有可供报告的跨运营商成功率。
