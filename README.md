# Retongue

Retongue 是一款面向 Apple 芯片 Mac 的输入法。当前测试版支持简体中文拼音输入，需要 macOS 26 或更新版本。

## 安装到当前用户

在项目根目录执行以下命令。构建需要 Swift 工具链和 Homebrew。

```sh
git submodule update --init
brew install opencc leveldb gflags glog yaml-cpp
./scripts/install-local.sh
```

构建脚本会下载并校验 librime 1.17.0，在项目的 `.build` 目录中准备引擎。安装位置为 `~/Library/Input Methods/Retongue.app`。

从菜单栏的输入法菜单选择 Retongue，在备忘录输入 `nihao`，按空格选出“你好”。如果没有看到 Retongue，请打开“系统设置 → 键盘 → 文字输入 → 编辑”，点加号并搜索 Retongue。

## 开发验证

XCTest 需要完整 Xcode。如果当前使用 Command Line Tools，可以在终端执行 `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`，仅对当前终端生效。

```sh
./scripts/prepare-librime.sh
swift test
swift run retongue-core-checks
shared_dir=$(./scripts/prepare-rime-data.sh)
swift run retongue-rime-checks "$shared_dir" "$(mktemp -d .build/rime-check.XXXXXX)"
./scripts/check-installed-input-sources.swift --user
```

单独运行 `swift run retongue-translation-checks` 可检查系统中英翻译模型。缺少模型时退出码为 2，不影响拼音选字。

## 打包

运行 `./scripts/build-installer.sh release` 生成面向所有用户的安装包和 SHA-256 校验文件，输出目录为 `.build/dist`。未指定签名身份和公证配置时，安装包仅供本机测试。请避免在同一台 Mac 上同时安装系统版与当前用户版。

第三方许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
