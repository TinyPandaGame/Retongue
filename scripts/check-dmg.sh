#!/bin/zsh
set -euo pipefail
project=${0:A:h:h}
image=${1:A}
pkg=${2:A}
phase=${3:-release}
test -f "$image" && test -f "$pkg"
case "$phase" in
  before-notarization|release) ;;
  *) exit 2 ;;
esac
codesign --verify --strict -R '=anchor apple generic and identifier "com.tinypanda.inputmethod.Retongue.diskimage" and certificate leaf[subject.OU] = "F82L8D4YCM"' "$image"
hdiutil verify -quiet "$image"
work=$(mktemp -d "$project/.build/dmg-verify.XXXXXX")
mount="$work/disk"
function detach_retongue_image {
  hdiutil detach -quiet "$mount" || return 1
  rmdir "$work"
}
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image" >/dev/null
trap 'detach_retongue_image' EXIT
"$project/.build/dmg-tools/bin/python" "$project/installer/dmg/check_contents.py" "$mount" "$pkg"
uninstaller="$mount/卸载 Retongue.app"
codesign --verify --strict --all-architectures -R '=anchor apple generic and identifier "com.tinypanda.inputmethod.Retongue.uninstaller" and certificate leaf[subject.OU] = "F82L8D4YCM"' "$uninstaller"
codesign --display --verbose=4 "$uninstaller" 2>&1 | grep 'flags=.*runtime'
pkgutil --check-signature "$mount/安装 Retongue.pkg" | grep -E 'Developer ID Installer: .*\(F82L8D4YCM\)'
xcrun stapler validate "$mount/安装 Retongue.pkg"
spctl --assess --type install --verbose=2 "$mount/安装 Retongue.pkg"
if [[ "$phase" == release ]]; then
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
  spctl --assess --type execute --verbose=2 "$uninstaller"
fi
