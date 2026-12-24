#!/bin/zsh
# Run on an Apple Silicon Mac with Rosetta installed. No system installation.
set -euo pipefail
project_dir=${0:A:h:h}
pkg=${1:?Pass the path of the universal package}
pkg=${pkg:A}
(cd "${pkg:h}" && shasum -a 256 -c "${pkg:t}.sha256")
work=$(mktemp -d "$project_dir/.build/check-package.XXXXXX")
trap '/bin/rm -rf "$work"' EXIT
pkgutil --expand-full "$pkg" "$work/expanded"
component="$work/expanded/Retongue-input-methods.pkg"
app="$component/Payload/Library/Input Methods/Retongue.app"
python3 "$project_dir/scripts/verify-universal.py" "$app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
test "$version" = "$(plutil -extract CFBundleShortVersionString raw -o - "$project_dir/Resources/Info.plist")"
test "$(xmllint --xpath 'string(/pkg-info/@version)' "$component/PackageInfo")" = "$version"
test "$(xmllint --xpath 'string(//options/@hostArchitectures)' "$work/expanded/Distribution")" = arm64,x86_64
test "$(xmllint --xpath 'string(//os-version/@min)' "$work/expanded/Distribution")" = 13.0
test "$(xmllint --xpath 'string(/pkg-info/@minimumSystemVersion)' "$component/PackageInfo")" = 13.0
for script in preinstall postinstall; do
  zsh -n "$component/Scripts/$script"
  cmp "$component/Scripts/$script" "$project_dir/installer/scripts/$script"
done
python3 "$project_dir/scripts/check-install-dictionaries.py" "$component/Scripts/postinstall" "$app"
for cpu in arm64 x86_64; do
  /usr/bin/arch "-$cpu" "$app/Contents/MacOS/RetongueIME" --check-packaged-runtime
done
