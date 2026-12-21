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

## Code signing policy

**Windows v0.4.1 is unsigned.** LightDesk has applied to [SignPath Foundation](https://signpath.org/) for free Windows code signing. You can check the [release files](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) against the [SHA-256 list](https://github.com/sontianye/LightDesk/releases/download/v0.4.1/SHA256SUMS-binaries.txt).

- **Committer, reviewer and approver** — [@sontianye](https://github.com/sontianye) maintains LightDesk, reviews outside contributions and must manually approve each production signing request. Repository and signing accounts require multi-factor authentication.
- **Scope** — Only the LightDesk Windows viewer, installer and uninstaller built from a public release tag qualify. Before approval, the maintainer checks the source revision, [packaging workflow](.github/workflows/packages.yml), artifact hashes and test results. Test signatures stay in CI.
- **Attribution** — If approved, releases signed through the [Foundation’s program](https://signpath.org/terms) will carry this credit. “Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).”

Read the [Windows privacy policy](#windows-privacy-policy) before connecting. Report unexpected signatures or modified downloads using the private reporting link above.

## Windows privacy policy

The Windows viewer has no LightDesk account, analytics or background sharing service. The installer adds the app, a Start menu shortcut and uninstall information for the current user. Installing or opening the viewer does not start a remote session.

When you enter an LD2 invitation and select **连接** (Connect), the viewer contacts these services to find the host.

- The [EMQX public broker](https://www.emqx.com/en/mqtt/public-mqtt5-broker) carries encrypted pairing messages. The broker can observe addresses, topic identifiers, message sizes and timing. Other subscribers may see encrypted messages. [EMQ privacy policy](https://www.emqx.com/en/policy/privacy-policy)
- STUN servers operated by [Cloudflare](https://www.cloudflare.com/privacypolicy/) and [Google](https://policies.google.com/privacy) can observe your public network address and port.

Each provider controls its own logging and retention. The two devices exchange network addresses and connect directly over WebRTC. Desktop video goes to the viewer. Keyboard and pointer input can go to a host that allows control. The pairing and STUN services do not relay this desktop traffic.

Select **断开** (Disconnect) to leave the session. Stop sharing on the host to revoke the invitation.

Windows v0.4.1 未签名。安装或打开控制端不会发起远程连接。输入 LD2 连接码并点击「连接」后，配对和地址发现服务可见网络地址等信息。画面和键鼠数据在两台设备间直接传输。点击「断开」可退出当前会话。在被控端停止共享才能撤销连接码。

## Scope

This is an experimental preview. There is no independent security audit or supported production release. Priorities for review include invitation handling, view-only enforcement, input reset on focus loss, worker framing, clipboard behavior and build artifacts. Never commit personal host lists, signing keys, access tokens or live session data.
