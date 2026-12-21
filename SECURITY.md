# Security & privacy · 安全与隐私

[Report a vulnerability privately on GitHub](https://github.com/sontianye/LightDesk/security/advisories/new) · [私下报告安全漏洞](https://github.com/sontianye/LightDesk/security/advisories/new)

**Keep vulnerability details out of public issues.** Include the affected version, platforms, connection mode and a minimal reproduction with synthetic data. Never include live invitations, credentials, SSH configuration, personal paths or real desktop recordings. If private reporting is unavailable, keep your report private until it is available again.

**请勿在公开 Issue 中提交漏洞细节。** 请通过上面的私密入口提供版本、两端系统、连接模式和基于合成画面的最小复现步骤。请移除连接码、凭据、SSH 配置、个人路径及真实桌面录像。私密入口暂时不可用时请保留报告。

## Sharing controls · 共享范围

- **LD2** — Anyone with the current invitation can reconnect while sharing is active. End sharing on the **host** to revoke the code. Closing a viewer window only disconnects that session. Start in demo mode, then try view-only before granting control.
- **SSH** — Mac shortcuts run the worker through the system SSH client with batch authentication and strict host key checking. They rely on your existing SSH trust and permissions. A configured host button opens a control session. Disconnecting ends this worker and leaves your SSH account available.
- **Text** — On X11, Mac composition and the SSH text sheet temporarily use the remote clipboard. Restoration is best effort. Clipboard history can retain text. Avoid sending secrets this way. Review line breaks before pasting into a shell.
- **Network** — LD2 uses public test signaling and STUN by default. Services can observe metadata such as addresses and timing. A successful local demo says nothing about WAN reachability. Keep the local HTTP mode on loopback or within a trusted tunnel. Never expose its port to the internet.

在主机上停止共享才能撤销 LD2 连接码。SSH 快捷按钮会直接申请控制，信任范围取决于现有 SSH 账户。X11 的文字输入可能留下剪贴板历史。默认公网配对依赖公共测试服务。详见[授权、网络与输入说明](docs/guide.md)。

## Scope

This is an experimental preview. There is no independent security audit or supported production release. Priorities for review include invitation handling, view-only enforcement, input reset on focus loss, worker framing, clipboard behavior and build artifacts. Never commit personal host lists, signing keys, access tokens or live session data.
