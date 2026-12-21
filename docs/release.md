# 发行检查清单

[LightDesk 0.4.1](https://github.com/sontianye/LightDesk/releases/tag/v0.4.1) 提供 Apache-2.0 源码和预编译预览包。下列检查用于维护者复核后续版本。每次仅发布本次明确选中的文件。

正式发行见[签名、公证和 TestFlight](signing.md)。

## 从标签打包

在 [Build preview packages](https://github.com/sontianye/LightDesk/actions/workflows/packages.yml) 选择主分支，手动输入已发布的标签。工作流从该标签读取应用源码，从主分支读取打包脚本。作业只有仓库读取权限，产物保留五天，不会自动发布。

- 核对每份产物的 GitHub SHA-256 和 `commit.txt`，确认与目标标签一致。Ubuntu 在两种架构上安装 DEB，Windows 验证安装和卸载，并比对安装后的程序和便携程序的 SHA-256。
- Android 只取 `unsigned.apk`。在发布机用 `apksigner` 和保管好的同一发布密钥签名，执行 `apksigner verify --verbose --print-certs` 和 `zipalign -c -P 16 4`。不要发布本机 `make android` 生成的测试包。单独备份密钥和口令。
- Mac 在干净标签下运行 `make compact`，使用 `make build CARGO_BUILD_TARGET=x86_64-apple-darwin` 另建 Intel 可执行文件。将两份程序用 `lipo -create` 合入应用副本，重新签名。用 `hdiutil verify` 验证镜像，挂载后用 `codesign --verify --all-architectures --strict` 检查并分别试跑。
- 需要 iOS 开发者预览时，将 `make ios` 生成的真机应用放进 `Payload/LightDesk.app` 后压缩为 IPA。未经签名的包必须明确标注，普通用户需等正式签名分发。
- 从公开下载地址重新下载附件并核对 SHA-256。0.4.1 的 `SHA256SUMS` 对应源码 tar.gz，`SHA256SUMS-binaries.txt` 对应预览包与第三方声明。

## 公开源码

- [ ] 检查 [LICENSE](../LICENSE)、[NOTICE](../NOTICE)、Cargo 元数据、两个 README 和[贡献指南](../CONTRIBUTING.md)是否一致。
- [ ] 确认[私密报告入口](https://github.com/sontianye/LightDesk/security/advisories/new)和 [SECURITY.md](../SECURITY.md) 仍可用。
- [ ] 复核待发代码、图像、历史样本和提交记录，排除主机清单、真实桌面、邀请链接、签名材料和本机网络信息。
- [ ] 查看 Linux 和 macOS [CI](https://github.com/sontianye/LightDesk/actions/workflows/ci.yml)，从干净检出构建，再解压源码包复测。
- [ ] 复核公共信令与 STUN 的使用范围和隐私说明。推荐用本机合成演示首次体验。

## 分发二进制前

- [ ] 在发布机运行 [第三方清单工具](dependencies.md)，逐项核对缺少原文的包、第三方声明和实际随包组件。六个目标中缺少单独许可文件的依赖已列出上游来源。将核实后的声明随对应包提供。
- [ ] 对计划支持的系统逐一测试安装、升级、权限、撤销、断线、输入与卸载。预览包逐项标明未实测的设备、签名与安装限制。
- [ ] 核对版本和包标识。对正式发行的 Mac 版本完成发行签名与公证，移动端换用正式签名。不要发布 Android 测试密钥、含 SSH 清单的个人安装包或旧包。
- [ ] 查验解压内容、归档元数据、路径与签名，再生成 SHA-256 校验清单。不要仅凭散列一致推断来源可信。

## 建议复核顺序

```sh
make test
make source
tmp=$(mktemp -d)
tar -xzf dist/LightDesk-source.tar.gz -C "$tmp"
cd "$tmp/LightDesk"
make test
make mac-test       # Mac 图形会话
make compact        # Apple Silicon，xz 5.4+
codesign --verify --strict dist/LightDesk.app
python3 scripts/notices.py aarch64-apple-darwin
```

`make source` 按[明确的输入规则](../scripts/package.py)选文件，在 Git 仓库中还会限定为已跟踪文件。它读取当前文件内容，未提交的编辑也会进入归档。请从干净的版本标签构建。工具会拒绝部分敏感格式和失效的本地文档路径，不能替代人工复核。

## 宣传前

核对[发布文案](launch.md)中的体积和性能是否匹配最终构建，附上[测试条件](validation-0.4.1.md)。确认下载链接指向对应版本。切勿直接分享个人安装目录、旧版 dist 目录或含真实桌面的照片。
