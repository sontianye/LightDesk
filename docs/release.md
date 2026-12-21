# 发行检查清单

[LightDesk](https://github.com/sontianye/LightDesk) 0.4.1 是 Apache-2.0 源码预览版。下列检查用于维护者复核后续版本。每次仅发布本次明确选中的文件。

## 公开源码

- [ ] 检查 [LICENSE](../LICENSE)、[NOTICE](../NOTICE)、Cargo 元数据、两个 README 和[贡献指南](../CONTRIBUTING.md)是否一致。
- [ ] 确认[私密报告入口](https://github.com/sontianye/LightDesk/security/advisories/new)和 [SECURITY.md](../SECURITY.md) 仍可用。
- [ ] 复核待发代码、图像、历史样本和提交记录，排除主机清单、真实桌面、邀请链接、签名材料和本机网络信息。
- [ ] 查看 Linux 和 macOS [CI](https://github.com/sontianye/LightDesk/actions/workflows/ci.yml)，从干净检出构建，再解压源码包复测。
- [ ] 复核公共信令与 STUN 的使用范围和隐私说明。推荐用本机合成演示首次体验。

## 分发二进制前

- [ ] 在发布机运行 [第三方清单工具](dependencies.md)，逐项核对缺少原文的包、第三方声明和实际随包组件。六个目标中缺少单独许可文件的依赖已列出上游来源。将核实后的声明随对应包提供。
- [ ] 对计划支持的系统逐一测试安装、升级、权限、撤销、断线、输入与卸载。缺设备的目标保留源码与构建说明即可。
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
