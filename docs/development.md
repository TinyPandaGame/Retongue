# 从源码构建 Retongue

Windows 0.0.4 的源码和构建步骤见 [Windows 构建和测试](../Windows/README.md#构建和测试)。以下是 macOS 版的开发与打包步骤。

[返回首页](../README.md) · [使用指南](guide.md) · [翻译核心](../Core/README.md)

## 安装到当前用户

开发者从源码构建需要完整 Xcode、Python 3 和使用 rustup 安装的 Rust。安装包用户无需准备开发工具。

```sh
git clone --recurse-submodules https://github.com/TinyPandaGame/Retongue.git
cd Retongue
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./scripts/install-local.sh
```

已有本地仓库时，在项目根目录执行 `git submodule update --init` 即可补齐词库。请勿同时安装系统版与个人目录版。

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

最后一项用于核对已装到个人目录的输入法，未安装时可跳过。默认测试用本机回环地址模拟断连和超时。macOS 26 及以上还可单独运行 `swift run retongue-translation-checks` 验证中英双向翻译。缺少中英语言包时该命令会返回退出码 2，不会自动下载。可选的 `RETONGUE_TEST_AUTH_FAILURE=1 swift test --filter testInvalidKey` 会用无效测试值向 DeepSeek 发送固定样本，检查认证失败时仍能上屏原文。

默认的更新检查测试使用模拟发布列表，覆盖版本比较、预发布版、无效安装包和访问受限。要验证客户端与 GitHub 实际返回的版本一致，可在联网时运行下面的命令。密钥编辑测试使用虚拟密钥和独立剪贴板。

```sh
curl -fsS 'https://api.github.com/repos/TinyPandaGame/Retongue/releases?per_page=100' -o .build/releases.json
RETONGUE_RELEASE_FIXTURE="$PWD/.build/releases.json" swift test --filter UpdateCheckTests
```

## GitHub 发布

每个版本共用一条发布记录，标签采用 `vX.Y.Z`。Windows 和 macOS 的安装包、各自的 SHA-256 校验文件及使用指南放在同一条记录中，发布说明用一张表列出两个下载入口。若两个平台分批交付，在同一条记录中补齐附件。

将新版设为最新正式版后，更新首页和使用指南，验证公开下载、校验值与 Mac 更新检查。确认新版完整可用后再移除旧发布记录，保留历史 Git 标签。0.0.4 的两个安装包来自不同源码提交，分别由 `v0.0.4`（macOS）和 `windows-v0.0.4`（Windows）标记。

## 打包

重复打包前，将要保留的同版本产物另存归档，避免覆盖已有的签名包和校验文件。

运行 `./scripts/build-installer.sh release` 生成通用安装包和 SHA-256 校验文件，输出目录为 `.build/dist`。脚本会从最终安装包解出应用，逐个验证两个架构的最低系统版本和依赖路径，并检查签名完整性、构建路径和疑似密钥。

安装包保留词典源文件和 librime 符号，构建时在临时目录验证 7 个词表均能生成。PKG 以 macOS 13 为最低版本使用 `--compression latest`，外层 DMG 使用 ULMO 压缩。

在已安装 Rosetta 的 Apple 芯片 Mac 上运行以下命令，离线验证包内的两种架构。该检查使用临时目录，无需安装输入法，也不会调用钥匙串或翻译服务。

```sh
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
./scripts/check-universal.sh ".build/dist/Retongue-$version-macOS-universal-unsigned.pkg"
```

### 制作正式版 DMG

用环境变量 `CODE_SIGN_IDENTITY` 和 `INSTALLER_SIGN_IDENTITY` 分别指定已安装的 Developer ID Application 和 Developer ID Installer 身份，用 `NOTARYTOOL_PROFILE` 指定钥匙串中的公证配置名称。打包机需要完整 Xcode 和 Python 3.13。修改标志后，先运行 `xcrun swift installer/dmg/Artwork.swift --brand` 同步应用图标、菜单栏模板和手册标志。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3.13 -m venv .build/dmg-tools
.build/dmg-tools/bin/python -m pip install --only-binary=:all: -r installer/dmg/requirements.txt
version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
pkg=".build/dist/Retongue-$version-macOS-universal.pkg"
./scripts/build-installer.sh release
./scripts/check-universal.sh "$pkg"
./scripts/build-dmg.sh "$pkg"
```

内层 PKG 单独签名、公证并装订。构建 DMG 时，脚本会在临时目录里测试卸载逻辑，签名通用卸载工具，生成三页使用说明和访达背景，再签名磁盘映像。先打开 `.build/dist` 里的 DMG 检查布局，推出磁盘后继续。

```sh
./scripts/notarize-dmg.sh "$pkg"
./scripts/check-dmg.sh "Releases/Retongue-$version/Retongue-$version-macOS-universal.dmg" "$pkg"
```

公证脚本会按映像的 SHA-256 记录提交编号。如果网络中断，保留原映像并重新运行公证脚本即可继续查询。通过 Apple 公证、票据装订和 Gatekeeper 检查后，正式映像和校验文件写入 `Releases/Retongue-版本号/`。发布前还应在独立的 Apple 芯片和 Intel Mac 上验证安装、首次配置、输入和卸载。

第三方许可见 [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md)，也可以从设置窗口打开。
