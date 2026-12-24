# Retongue

Retongue 是适用于 Apple 芯片和 Intel Mac 的通用输入法，构建目标为 macOS 13 及以上。在当前输入框里打完整句，确认后再上屏。

## 首次安装

同一个安装包包含 arm64 和 x86_64。安装器会把输入法放入 `/Library/Input Methods/Retongue.app`，并为当前登录用户尝试启用。安装需要管理员授权。请避免同时安装个人目录版和系统版。文件名带 `unsigned` 的包仅用于受控测试，尚未通过 Developer ID 签名和 Apple 公证，macOS 可能阻止安装。

1. 在屏幕右上角的输入法菜单中选择 Retongue。若没有出现，请在「系统设置 → 键盘 → 文字输入 → 编辑」中点 ＋ 添加。必要时注销后重新登录。
2. 首次引导会检测启用状态。选择输入和输出语言。要在本机直接选字，可以点「先用本机输入」。要使用云端翻译，请选服务并填写自己的 API key。
3. 点「保存并试用」，再点「运行示例」。云端模式只在你点击后向所选服务发送该固定示例和读音。试用完成后可以在备忘录等应用中输入自己的句子。

引导可以跳过，已有配置的用户升级后不会自动弹出。需要再次打开时，在输入法菜单中点「使用引导…」。

## 开始使用

在输入法菜单中选择 Retongue，打开「Retongue 设置…」。输入和输出都可以选简体中文、繁体中文、英文或粤语。点中间的双箭头就能互换方向，点「保存设置」记住选择。输入法菜单也可以直接切换。

- 简体和繁体用拼音输入，粤语用粤拼输入，英文直接打字。
- 选相同语言时直接上屏。简繁互转在本机完成。这两种用法都不需要 API key。
- 其他方向按整句意思和语气翻译。默认用 DeepSeek 的 `deepseek-flash`。也可以选择 OpenAI，或填写兼容 OpenAI Chat Completions 的 HTTPS 地址和模型。
- 每个地址单独记住模型和 API key。保存后再次打开，密钥从本机钥匙串回填，默认隐藏。点眼睛可以查看，再点一次可隐藏并编辑。切换服务或窗口失去焦点时重新隐藏。
- 点「测试连接」会向所选地址发送固定的“你好”和 `nihao`。测试不会更改当前使用的服务。

例如，选择「简 → 英」，输入 `nihao` 后按空格选字。光标处会显示“你好”。停顿 500 毫秒后开始翻译，译文会在原位置逐步出现。浮层显示原文，高亮 AI 纠正的字。

| 操作 | 结果 |
| --- | --- |
| 选字时按数字、空格或 ↑ ↓ | 按序号选字、选当前候选或移动高亮 |
| 选字时按回车 | 选当前候选并立即翻译 |
| 等待时按回车 | 立即翻译 |
| 看到完整译文后按回车 | 上屏译文 |
| 空格 | 英文输入时始终用于分词，拼音和粤拼选字后可催译或确认完整译文 |
| Shift + 回车 | 上屏自己选的原文，出错时也可用 |
| 译完后按 Esc 或退格 | 恢复原文，暂停自动翻译 |
| 云端译完后按 ↓ 或 ↑ | 取另一种译法或回看已有译法 |
| Control + Option + 0 | 切换拼音和粤拼输入 |
| Control + Option + 1 / 2 / 3 / 4 | 分别切换输出为简体中文、粤语、英文、繁体中文 |
| 切换到其他应用 | 正在输入的读音按当前候选处理，光标处的文字上屏一次 |

使用云端翻译时，你选好的文字和读音会发送到你填写的 AI 服务。本应用不保存这些内容。密码框里的内容不会被读取或发送。

## 安装到当前用户

开发者从源码构建需要完整 Xcode、Python 3 和使用 rustup 安装的 Rust。安装包用户无需准备开发工具。

```sh
git submodule update --init
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/install-local.sh
```

脚本会校验并解压 librime 1.17.0 的官方通用构建及配套 OpenCC 数据，构建两种架构的 Rust 静态库，再安装到 `~/Library/Input Methods/Retongue.app`。如菜单中没有 Retongue，请打开「系统设置 → 键盘 → 文字输入 → 编辑」添加它。本地重新签名后，钥匙串可能要求再次确认访问。

## 开发验证

XCTest 需要完整 Xcode。以下命令只对当前终端指定开发工具目录。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/prepare-universal.sh
cargo test --manifest-path Core/Cargo.toml --locked
swift test
swift run retongue-core-checks
shared_dir=$(./scripts/prepare-rime-data.sh)
swift run retongue-rime-checks "$shared_dir" "$(mktemp -d .build/rime-check.XXXXXX)"
./scripts/check-installed-input-sources.swift --user
```

默认测试只用本机回环地址模拟断连和超时。可选的 `RETONGUE_TEST_AUTH_FAILURE=1 swift test --filter testInvalidKey` 会用无效测试值向 DeepSeek 发送固定样本，检查认证失败时仍能上屏原文。

## 打包

运行 `./scripts/build-installer.sh release` 生成通用安装包和 SHA-256 校验文件，输出目录为 `.build/dist`。脚本会从最终安装包解出应用，逐个验证两个架构的最低系统版本和依赖路径，并检查签名完整性、构建路径和疑似密钥。

在已安装 Rosetta 的 Apple 芯片 Mac 上运行以下命令，离线验证包内的两种架构。该检查使用临时目录，无需安装输入法，也不会调用钥匙串或翻译服务。

```sh
./scripts/check-universal.sh .build/dist/Retongue-0.3.0-macOS-universal-unsigned.pkg
```

准备对外发布时，用环境变量 `CODE_SIGN_IDENTITY` 和 `INSTALLER_SIGN_IDENTITY` 分别指定已安装的 Developer ID Application 和 Developer ID Installer 身份，用 `NOTARYTOOL_PROFILE` 指定钥匙串中的公证配置名称。再次执行打包脚本，完成签名、公证和装订。发布前在独立的 Apple 芯片和 Intel Mac 上验证安装、首次配置和输入，并确认 Gatekeeper 接受安装包。

第三方许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，也可以从设置窗口打开。
