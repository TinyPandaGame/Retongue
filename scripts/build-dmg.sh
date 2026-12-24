#!/bin/zsh
# Build a Developer ID DMG around an already signed and stapled Retongue PKG.
set -euo pipefail
project=${0:A:h:h}
cd "$project"
: "${CODE_SIGN_IDENTITY:?Set the Developer ID Application identity}"
export MACOSX_DEPLOYMENT_TARGET=13.0
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
number=$(/usr/bin/plutil -extract CFBundleVersion raw -o - Resources/Info.plist)
name="Retongue-$version-macOS-universal"
source_pkg=${1:-"$project/Releases/Retongue-$version/$name.pkg"}
source_pkg=${source_pkg:A}
test "${source_pkg:t}" = "$name.pkg"
venv="$project/.build/dmg-tools/bin"
test -x "$venv/dmgbuild" || { echo 'Install installer/dmg/requirements.txt in .build/dmg-tools first.' >&2; exit 1; }
(cd "${source_pkg:h}" && shasum -a 256 -c "$name.pkg.sha256")
pkgutil --check-signature "$source_pkg" | grep -E 'Developer ID Installer: .*\(F82L8D4YCM\)'
xcrun stapler validate "$source_pkg"
spctl --assess --type install --verbose=2 "$source_pkg"
mkdir -p .build/dist
stage=$(mktemp -d "$project/.build/dmg-stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
export CLANG_MODULE_CACHE_PATH="$project/.build/dmg-tools/SwiftModuleCache"
src=installer/dmg
pkgutil --expand-full "$source_pkg" "$stage/expanded"
payload="$stage/expanded/Retongue-input-methods.pkg/Payload/Library/Input Methods/Retongue.app"
test "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$payload/Contents/Info.plist")" = "$version"
test "$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$payload/Contents/Info.plist")" = "$number"
for icon in Retongue.icns InputSourceIconTemplate.tiff; do
  cmp "Resources/$icon" "$payload/Contents/Resources/$icon"
done
xcrun swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" "$src/Removal.swift" "$src/CheckRemoval.swift" -o "$stage/check"
"$stage/check" "$payload"
xcrun swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" "$src/Artwork.swift" "$stage" "$version"
"$venv/python" "$src/manual.py" "$stage/使用说明.pdf" "$version"
cp "$source_pkg" "$stage/安装 Retongue.pkg"
app="$stage/卸载 Retongue.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$stage/Uninstall.icns" "$app/Contents/Resources/"
cp "$src/Uninstall.plist" "$app/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleVersion -string "$number" "$app/Contents/Info.plist"
for cpu in arm64 x86_64; do
  xcrun swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -target "$cpu-apple-macosx13.0" \
    -O -swift-version 5 -Xlinker -no_adhoc_codesign "$src/Removal.swift" "$src/Uninstall.swift" -o "$stage/$cpu"
done
xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$app/Contents/MacOS/RetongueUninstall"
codesign --options runtime --timestamp --sign "$CODE_SIGN_IDENTITY" "$app"
codesign --verify --strict --all-architectures "$app"
"$venv/dmgbuild" --no-hidpi -s "$src/layout.py" -D "stage=$stage" "Retongue $version" "$stage/$name.dmg"
codesign --timestamp --identifier com.tinypanda.inputmethod.Retongue.diskimage \
  --sign "$CODE_SIGN_IDENTITY" "$stage/$name.dmg"
"$project/scripts/check-dmg.sh" "$stage/$name.dmg" "$source_pkg" before-notarization
mv "$stage/$name.dmg" ".build/dist/$name.dmg"
echo "$project/.build/dist/$name.dmg"
