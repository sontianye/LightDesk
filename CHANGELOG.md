# 更新记录 · Changelog

## 0.4.1 · Preview

- **[下载预览包](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1)**　提供 Mac 通用 DMG、Ubuntu 双架构 DEB、Windows x64 安装与便携版、Android ARM64 签名 APK 和单文件网页。另有 iOS 未签名 IPA，仅供开发者签名。
- **Mac 多窗口**　⌘N 新建连接，菜单栏切换窗口，⌘W 只关闭当前会话。窗口各自管理视频、输入和重连。失焦时释放输入，长按窗口快捷键不会重复开关。
- **Ubuntu 中文输入**　通过 SSH 可切换远端按键与 Mac 输入法，多行文字用 ⌘↩ 提交。需要更新远端脚本并重新连接。详见[使用指南](docs/guide.md#在-ubuntu-上输入中文)。
- **个人设置**　SSH 主机列表移出应用包，升级个人安装前请按[迁移步骤](docs/guide.md#mac-的-ssh-主机按钮)保留自己的配置。
- **发布准备**　增加源码打包、隐私回归测试、跨平台检查和第三方依赖清单。

Mac now supports multiple independent viewer windows. SSH text input supports local composition on X11 with the updated Ubuntu worker. Move legacy SSH shortcuts to Application Support before replacing a personalized app.

## 0.4.0

Apple 原生端加入满足条件时的纵向滚动增量传输。保留[测试条件、原始数据和已知限制](docs/validation.md)。
