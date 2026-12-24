#!/bin/zsh

set -euo pipefail

project_dir=${0:A:h:h}
configuration=${1:-release}
code_sign_identity=${CODE_SIGN_IDENTITY:--}
app_bundle="$project_dir/.build/Retongue.app"

cd "$project_dir"

export MACOSX_DEPLOYMENT_TARGET=13.0
"$project_dir/scripts/prepare-universal.sh"
build_args=(-c "$configuration" --arch arm64 --arch x86_64)
swift build "${build_args[@]}" --product RetongueIME
swift build "${build_args[@]}" --product retongue-rime-checks
binary_dir=$(swift build "${build_args[@]}" --show-bin-path)

/bin/rm -rf "$app_bundle"
mkdir -p "$app_bundle/Contents/MacOS"
mkdir -p "$app_bundle/Contents/Resources/Rime"
mkdir -p "$app_bundle/Contents/Resources/ThirdPartyLicenses"

cp "$project_dir/Resources/Info.plist" "$app_bundle/Contents/Info.plist"
cp "$binary_dir/RetongueIME" "$app_bundle/Contents/MacOS/RetongueIME"
rime="$app_bundle/Contents/Resources/Rime"
"$project_dir/scripts/prepare-rime-data.sh" "$rime" >/dev/null
# Check that the shipped sources can generate every table. The installer
# builds these locally for the desktop user instead of shipping two copies.
work=$(/usr/bin/mktemp -d "$project_dir/.build/rime-pack.XXXXXX")
trap '/bin/rm -rf "$work"' EXIT
"$binary_dir/retongue-rime-checks" "$rime" "$work" >&2
for file in luna_pinyin.{table,reverse,prism}.bin luna_pinyin_simp.prism.bin \
            retongue_jyutping.{table,reverse,prism}.bin; do
  test -s "$work/build/$file"
done
cp "$project_dir/Resources/InputSourceIconTemplate.tiff" "$app_bundle/Contents/Resources/InputSourceIconTemplate.tiff"
cp "$project_dir/Resources/Retongue.icns" "$app_bundle/Contents/Resources/Retongue.icns"
cp "$project_dir/LICENSE" "$app_bundle/Contents/Resources/Retongue-LICENSE.txt"
cp "$project_dir/THIRD_PARTY_NOTICES.md" "$app_bundle/Contents/Resources/THIRD_PARTY_NOTICES.md"
cp "$project_dir/installer/ThirdPartyLicenses"/{librime,glog,leveldb,marisa,opencc,yaml-cpp,Boost,darts-clone,utf8cpp,rapidjson}-* \
  "$app_bundle/Contents/Resources/ThirdPartyLicenses/"
cp "$project_dir/Vendor/rime-prelude/LICENSE" \
  "$app_bundle/Contents/Resources/ThirdPartyLicenses/RimePrelude-LICENSE.txt"
cp "$project_dir/Vendor/rime-luna-pinyin/LICENSE" \
  "$app_bundle/Contents/Resources/ThirdPartyLicenses/LunaPinyin-LICENSE.txt"
cp "$project_dir/Vendor/rime-essay/LICENSE" \
  "$app_bundle/Contents/Resources/ThirdPartyLicenses/RimeEssay-LICENSE.txt"

licenses="$app_bundle/Contents/Resources/ThirdPartyLicenses"
cp Vendor/rime-cantonese/LICENSE-CC-BY "$licenses/rime-cantonese-CC-BY-4.0.txt"
cp Core/LICENSE "$licenses/ds-input-LICENSE.txt"
cp Core/licenses/Unicode-ICU4X.txt Core/licenses/Unicode-ident.txt "$licenses/"
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  cargo metadata --manifest-path Core/Cargo.toml --locked --offline --format-version 1 \
    --filter-platform "$target" | python3 scripts/rust-notices.py > "$work/$target.txt"
done
cmp "$work/aarch64-apple-darwin.txt" "$work/x86_64-apple-darwin.txt" || {
  echo "Review the platform-specific Rust license lists before release." >&2
  exit 65
}
cp "$work/aarch64-apple-darwin.txt" "$licenses/Rust-LICENSES.txt"
for module in rime-prelude rime-luna-pinyin rime-essay; do
  cp "$project_dir/Vendor/$module/AUTHORS" \
    "$app_bundle/Contents/Resources/ThirdPartyLicenses/$module-AUTHORS.txt"
done
"$project_dir/scripts/embed-rime-runtime.sh" "$app_bundle" >/dev/null

sign_item() {
  local item=$1
  if [[ "$code_sign_identity" == "-" ]]; then
    codesign --force --sign - "$item"
  else
    codesign --force --options runtime --timestamp --sign "$code_sign_identity" "$item"
  fi
}

for library in "$app_bundle"/Contents/Frameworks/*.dylib; do
  sign_item "$library"
done
sign_item "$app_bundle"

plutil -lint "$app_bundle/Contents/Info.plist"
python3 scripts/verify-universal.py "$app_bundle"
echo "$app_bundle"
