# Retongue

Retongue 是面向 Apple 芯片 Mac 的输入法，需要 macOS 26 或更高版本。在当前输入框里打完整句，确认后再上屏。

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

构建需要 Swift、Rust、Python 3 和 Homebrew。运行以下命令。

```sh
git submodule update --init
brew install opencc leveldb gflags glog yaml-cpp
./scripts/install-local.sh
```

脚本校验并准备 librime 1.17.0，构建 Rust 静态库，再安装到 `~/Library/Input Methods/Retongue.app`。如菜单中没有 Retongue，请打开「系统设置 → 键盘 → 文字输入 → 编辑」添加它。本地重新签名后，钥匙串可能要求再次确认访问。

## 开发验证

XCTest 需要完整 Xcode。以下命令只对当前终端指定开发工具目录。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/prepare-librime.sh
cargo test --manifest-path Core/Cargo.toml --locked
cargo build --manifest-path Core/Cargo.toml --locked --release --lib
swift test
swift run retongue-core-checks
shared_dir=$(./scripts/prepare-rime-data.sh)
swift run retongue-rime-checks "$shared_dir" "$(mktemp -d .build/rime-check.XXXXXX)"
./scripts/check-installed-input-sources.swift --user
```

默认测试只用本机回环地址模拟断连和超时。可选的 `RETONGUE_TEST_AUTH_FAILURE=1 swift test --filter testInvalidKey` 会用无效测试值向 DeepSeek 发送固定样本，检查认证失败时仍能上屏原文。

## 打包

运行 `./scripts/build-installer.sh release` 生成安装包和 SHA-256 校验文件，输出目录为 `.build/dist`。未签名、未公证的包仅供本机测试。请避免在同一台 Mac 上同时安装系统版与当前用户版。

第三方许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，也可以从设置窗口打开。
