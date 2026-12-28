#!/bin/zsh
set -euo pipefail

project_dir=${0:A:h:h}
destination_dir="$HOME/Library/Input Methods"
destination_bundle="$destination_dir/Retongue.app"
if [[ -e "/Library/Input Methods/Retongue.app" || -L "$destination_bundle" ]]; then
  echo "检测到系统版或符号链接，已停止安装，以免重复注册 Retongue。" >&2
  exit 1
fi
if [[ -e "$destination_bundle" ]] && [[ $(/usr/libexec/PlistBuddy \
  -c 'Print :CFBundleIdentifier' "$destination_bundle/Contents/Info.plist") != com.tinypanda.inputmethod.Retongue ]]; then
  echo "目标位置已被其他应用占用，已停止安装。" >&2
  exit 1
fi

"$project_dir/scripts/build-app.sh" release
mkdir -p "$destination_dir"
# Replace the whole bundle so upgrades cannot inherit obsolete ARM-only dylibs.
work=$(mktemp -d "$project_dir/.build/local-install.XXXXXX")
ditto "$project_dir/.build/Retongue.app" "$work/Retongue.app"
codesign --verify --deep --strict "$work/Retongue.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [[ -x "$lsregister" ]]; then
  "$lsregister" -u "$project_dir/.build/Retongue.app" >/dev/null 2>&1 || true
fi
xcrun swiftc "$project_dir/scripts/update-input-source.swift" -o "$work/handoff"
resume=$("$work/handoff" prepare)
restore_source() {
  if [[ "$resume" == restore ]]; then "$work/handoff" restore; fi
}
trap restore_source EXIT
if [[ -d "$destination_bundle" ]]; then
  mv "$destination_bundle" "$work/previous"
fi
if ! mv "$work/Retongue.app" "$destination_bundle"; then
  if [[ -d "$work/previous" ]]; then mv "$work/previous" "$destination_bundle"; fi
  exit 1
fi
codesign --verify --deep --strict "$destination_bundle"
binary="$destination_bundle/Contents/MacOS/RetongueIME"
"$binary" --prepare-dictionaries
if [[ -x "$lsregister" ]]; then
  "$lsregister" -f "$destination_bundle"
fi
if ! "$binary" --install-input-source; then
  echo "文件已安装，但系统尚未启用 Retongue。请在系统设置 → 键盘 → 文字输入 → 编辑中添加 Retongue。" >&2
  echo "启用后可运行 ./scripts/check-installed-input-sources.swift --user 复核。" >&2
  exit 1
fi
sleep 1
"$binary" --verify-input-source
"$project_dir/scripts/check-installed-input-sources.swift" --user
# Start through Launch Services so the independent menu can follow selection
# even when the foreground client has stopped requesting IMK sessions.
/usr/bin/open -g "$destination_bundle"
restore_source
trap - EXIT
echo "已安装 $destination_bundle"
