# 按目标核对第三方许可

在仓库根目录运行[清单工具](../scripts/notices.py)。需要 Python 3.9+、Rust、Cargo 和对应版本的本机依赖缓存。工具只做离线查询，缺少缓存时会报错，保留现有锁文件。

```sh
python3 scripts/notices.py                        # 六个预览目标
python3 scripts/notices.py aarch64-apple-darwin   # 也可以列出一个或多个目标
```

每个目标生成一份 `dist/notices/<target>.txt`，供打包前核对。报告列出包名、版本、Cargo 清单声明的许可表达式和匹配文件数，随后列出缺少独立原文的包。相同内容合并展示，保留所有来源及包内相对路径。生成文件不入库。

工具使用 `cargo tree --offline --locked --target <target> --edges normal,build` 选出普通依赖和构建依赖，再从 `cargo metadata` 读取声明，收集包内的许可、版权和 NOTICE 等文本。交叉构建时，构建依赖可能随编译主机变化。请在实际发布环境复跑。

发布前逐项检查缺失文本、组合许可和随包的第三方代码。文件名匹配可能遗漏源码头或 README 中的声明。清单不判断最终链接内容，也不覆盖系统框架、GStreamer 插件、编译器运行库、媒体编码相关权利或 LightDesk 自身的许可。

## 0.4.1 源码预览版的核对结果

六个目标各有四个包未随 crate 附带单独的许可文件。三项依赖为所有目标共用，另一项随平台变化。下表共六个不同的包，链接固定到各自发布时的上游提交。

| 包与上游 Cargo.toml | 目标 | 清单声明 | 同一提交的仓库根目录原文 |
| --- | --- | --- | --- |
| [`is 0.12.1`](https://github.com/algesten/str0m/blob/6b996d994df0f333c943e77fba2cc35ee484cabe/crates/is/Cargo.toml) | 全部 | `MIT OR Apache-2.0` | [MIT · 6b996d994](https://github.com/algesten/str0m/blob/6b996d994df0f333c943e77fba2cc35ee484cabe/LICENSE-MIT.txt) |
| [`str0m-proto 0.8.0`](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/crates/proto/Cargo.toml) | 全部 | `MIT OR Apache-2.0` | [MIT · 5f2183ce7](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/LICENSE-MIT.txt) |
| [`mqttbytes 0.6.0`](https://github.com/bytebeamio/rumqtt/blob/2c7bbe5638581e8100715428ae46463650631339/mqttbytes/Cargo.toml) | 全部 | `Apache-2.0` | [Apache-2.0 · 2c7bbe563](https://github.com/bytebeamio/rumqtt/blob/2c7bbe5638581e8100715428ae46463650631339/LICENSE) |
| [`str0m-apple-crypto 0.7.0`](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/crypto/apple-crypto/Cargo.toml) | macOS、iOS | `MIT OR Apache-2.0` | [MIT · 5f2183ce7](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/LICENSE-MIT.txt) |
| [`str0m-aws-lc-rs 0.7.0`](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/crypto/aws-lc-rs/Cargo.toml) | Linux 两种架构 | `MIT OR Apache-2.0` | [MIT · 5f2183ce7](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/LICENSE-MIT.txt) |
| [`str0m-rust-crypto 0.7.0`](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/crypto/rust-crypto/Cargo.toml) | Windows、Android | `MIT OR Apache-2.0` | [MIT · 5f2183ce7](https://github.com/algesten/str0m/blob/5f2183ce7c67117cd1960dfeb11bed11fc188b66/LICENSE-MIT.txt) |

本次逐一比对了六个 `.crate` 文件的 SHA-256 与 [Cargo.lock](../Cargo.lock) 中的校验值。再按各包的 `.cargo_vcs_info.json` 定位提交，核对包内 `Cargo.toml.orig` 与上表的上游清单，均一致。

两次 str0m 提交中的 MIT 文本相同，与 `str0m 0.26.0` 附带的 `LICENSE-MIT.txt` 也相同。六份报告都能找到这份文本及 rumqtt 的 Apache-2.0 完整文本，但清单工具仅按包内文件标注来源。准备二进制发行时，请将实际随包的组件与采用的许可原文、版权信息和附加声明逐一对应。更新锁文件后需重新核对。
