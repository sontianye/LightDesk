# 签名、公证和 TestFlight

[0.4.1 的预览包](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) 保留原有的签名状态。下列步骤用于下一次发行，执行构建检查不会更新下载链接。正式签名之前，核对源码、构建日志、文件名和输入文件的 SHA-256。私钥、配置描述文件和带签名凭据的日志请留在发行设备上。

## Mac 通用版

在 Mac 钥匙串中安装 [Developer ID Application](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) 证书和对应的私钥。使用 `xcrun notarytool store-credentials LightDesk` 交互式配置公证凭据。用 `security find-identity -v -p codesigning` 查看本机的证书指纹。

下例中的散列只对应 0.4.1 的通用 DMG。换版本时要重新核对输入文件。

```sh
image=dist/0.4.1-preview/downloads/LightDesk-0.4.1-macOS-universal.dmg
digest=095e1676179f47a99fe64a9cee56bf9f5dcd65dfecb039447af5249b7c3eb09f
bash scripts/sign-macos.sh check "$image" "$digest"
```

检查模式会挂载只读镜像，在临时副本上使用强化运行时和本地签名，验证两个架构后试跑合成视频。要[提交 Apple 公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)，设置环境变量 `MAC_IDENTITY` 为所选证书的 40 位大写指纹，`NOTARY_PROFILE` 为配置名，再执行下列命令。

```sh
bash scripts/sign-macos.sh release "$image" "$digest"
```

脚本分别提交 App 和 DMG，核对 Apple 的 Accepted 状态、附加的公证票据和 Gatekeeper 评估结果。成功后终端显示最终 DMG 的位置和 SHA-256。ARM64 精简包需单独处理，不能沿用 DMG 的公证结果。

## Windows x64

使用带 Windows SDK、NSIS 3.08+ 和 PowerShell 的发行机。在当前用户的个人证书存储中配置受信任的代码签名证书及其私钥提供程序。设置 `WINDOWS_CERT_THUMBPRINT` 为证书的指纹。脚本使用 [Microsoft SignTool](https://learn.microsoft.com/windows/win32/seccrypto/signtool)，证书提供程序可能要求本人确认。

```powershell
$zip = 'dist/0.4.1-preview/downloads/LightDesk-0.4.1-Windows-x64.zip'
$digest = '81b3543e64ee7ec14b9becbc786658633f513ea70484343f937f5b78ccf8cdcd'
./scripts/sign-windows.ps1 -Zip $zip -Sha256 $digest -Thumbprint $env:WINDOWS_CERT_THUMBPRINT
```

这份 ZIP 是 0.4.1 的便携包。脚本先签应用，再由 NSIS 生成并签署卸载程序，最后签署安装程序。使用 SHA-256 和 DigiCert 的 RFC 3161 时间戳服务。只分发验证通过的输出目录 `release` 里的 EXE 和 ZIP。

GitHub 托管任务用一次性证书检查打包顺序，不会把它设为系统信任的根或上传测试签名包。即使发行签名有效，新下载文件也可能出现 [SmartScreen 信誉提示](https://learn.microsoft.com/windows/apps/package-and-deploy/smartscreen-reputation)。

## iPhone 和 iPad

使用 [Xcode 26 和 iOS 26 SDK 或更高版本](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a/)，安装对应 iOS 平台及模拟器运行时。应用仍支持 iOS / iPadOS 17 及以上。仓库 CI 只运行归档检查，不持有发行密钥。

```sh
rustup target add aarch64-apple-ios
bash scripts/testflight.sh check
```

正式上传前，在 Xcode 选择有权限的 Apple Developer Program 团队，在 App Store Connect 创建匹配的 App 记录。配置以下环境变量。

| 名称 | 内容 |
| --- | --- |
| `APPLE_TEAM_ID` | 有发行权限的开发者团队 ID |
| `IOS_BUNDLE_ID` | 与 App 记录一致的已注册 Bundle ID |
| `IOS_BUILD_NUMBER` | 该版本尚未上传过的构建号 |
| `ASC_KEY_PATH`、`ASC_KEY_ID`、`ASC_ISSUER_ID` | 选用团队 API 密钥时填写。已登录 Xcode 可省略 |

执行 `bash scripts/testflight.sh upload` 会启用自动签名并上传到 App Store Connect。先复核隐私信息和[加密合规问题](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)。LightDesk 使用 WebRTC、TLS 和应用内 AES-GCM，脚本没有预填豁免结论。当前 iOS 归档中的 Rust 回溯代码用 `fstat` 获取应用内映像的文件元数据，隐私清单声明 C617.1。更换依赖后需重新核对。

待 Apple 处理完成，填写反馈邮箱、审核联系人、测试说明，按 [Apple 的外部测试流程](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/) 创建测试组并提交审核。确认有获准外测的构建后开启公开邀请。用非团队成员的设备验证链接，再放到 README 和 Release。不要在审核说明中放置真实桌面的长期连接码。
