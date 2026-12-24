# Retongue

Retongue 是面向 Apple 芯片 Mac 的输入法，需要 macOS 26 或更高版本。当前测试版支持简体中文拼音转英文。

## 开始使用

在输入法菜单里选择 Retongue，打开「Retongue 设置…」。填写 OpenAI 兼容的 HTTPS 服务地址、模型和 API key。默认使用 DeepSeek 的 `deepseek-flash`。点「测试连接」会发送固定的“你好”和 `nihao`。点「保存设置」后，密钥只保存在本机钥匙串里。

输入 `nihao` 后按空格选字，光标处会显示“你好”。停顿 500 毫秒后开始翻译，译文会在原位置逐步出现。浮层显示中文，高亮 AI 纠正的字。

| 操作 | 结果 |
| --- | --- |
| 选字时按数字、空格或 ↑ ↓ | 按序号选字、选当前候选或移动高亮 |
| 选字时按回车 | 选当前候选并立即翻译 |
| 等待时按回车或空格 | 立即翻译 |
| 看到完整译文后按回车或空格 | 上屏译文 |
| Shift + 回车 | 上屏自己选的原文，出错时也可用 |
| 译完后按 Esc 或退格 | 恢复原文，暂停自动翻译 |
| 译完后按 ↓ 或 ↑ | 取另一种译法或回看已有译法 |
| 切换到其他应用 | 正在输入的拼音按当前候选处理，光标处的文字上屏一次 |

你选好的文字和读音会发送到你填写的 AI 服务。本应用不保存这些内容。密码框里的内容不会被读取或发送。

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
