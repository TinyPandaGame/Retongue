#!/bin/zsh

set -euo pipefail
export COPYFILE_DISABLE=1

project_dir=${0:A:h:h}
configuration=${1:-release}
architecture=arm64,x86_64
app_sign_identity=${CODE_SIGN_IDENTITY:--}
installer_sign_identity=${INSTALLER_SIGN_IDENTITY:-}
notarytool_profile=${NOTARYTOOL_PROFILE:-}
distribution_template="$project_dir/installer/Distribution.xml"
resources_source="$project_dir/installer/Resources"
package_scripts="$project_dir/installer/scripts"
dist_dir="$project_dir/.build/dist"

for tool in pkgbuild productbuild pkgutil otool codesign lipo xmllint; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Missing required developer tool: $tool" >&2
    exit 69
  fi
done

if [[ ! -x "$project_dir/scripts/embed-rime-runtime.sh" ]]; then
  echo "scripts/embed-rime-runtime.sh must be executable" >&2
  exit 66
fi

package_version=$(/usr/libexec/PlistBuddy \
  -c 'Print :CFBundleShortVersionString' "$project_dir/Resources/Info.plist")
full_version="$package_version"

if [[ "$app_sign_identity" == "-" && -z "$installer_sign_identity" ]]; then
  signature_suffix=-unsigned
elif [[ "$app_sign_identity" != "-" && -n "$installer_sign_identity" ]]; then
  signature_suffix=
else
  echo "Public signing requires both CODE_SIGN_IDENTITY and INSTALLER_SIGN_IDENTITY." >&2
  exit 64
fi

package_filename="Retongue-${package_version}-macOS-universal${signature_suffix}.pkg"
output_package="$dist_dir/$package_filename"

mkdir -p "$project_dir/.build" "$dist_dir"
work_dir=$(/usr/bin/mktemp -d "$project_dir/.build/installer.XXXXXX")
staged_package="$work_dir/$package_filename"
cleanup() {
  /bin/rm -rf "$work_dir"
}
trap cleanup EXIT

/bin/rm -f "$output_package" "$output_package.sha256"

CODE_SIGN_IDENTITY="$app_sign_identity" \
  "$project_dir/scripts/build-app.sh" "$configuration" >/dev/null

payload_root="$work_dir/root"
payload_input_methods="$payload_root/Library/Input Methods"
mkdir -p "$payload_input_methods"
/usr/bin/ditto "$project_dir/.build/Retongue.app" \
  "$payload_input_methods/Retongue.app"
/usr/bin/xattr -cr "$payload_root"

python3 "$project_dir/scripts/verify-universal.py" "$payload_input_methods/Retongue.app"

for opencc_resource in \
  t2s.json \
  t2hk.json \
  t2tw.json \
  TSPhrases.ocd2 \
  TSCharacters.ocd2 \
  HKVariants.ocd2 \
  TWVariants.ocd2; do
  if [[ ! -r "$payload_input_methods/Retongue.app/Contents/Resources/Rime/opencc/$opencc_resource" ]]; then
    echo "Chinese input method is missing OpenCC data: $opencc_resource" >&2
    exit 65
  fi
done

component_plist="$work_dir/components.plist"
pkgbuild --analyze --root "$payload_root" "$component_plist" >/dev/null

# pkgbuild otherwise treats bundles as relocatable and may silently reinstall an
# input method at a previously registered user-domain path. Keep Retongue
# pinned to /Library/Input Methods so the payload and postinstall agree.
chinese_component_count=0
component_index=0
while component_path=$(/usr/libexec/PlistBuddy \
  -c "Print :$component_index:RootRelativeBundlePath" \
  "$component_plist" 2>/dev/null); do
  case "$component_path" in
    "Library/Input Methods/Retongue.app")
      # macOS 27 can omit this key in --analyze output.
      /usr/bin/plutil -replace "${component_index}.BundleIsRelocatable" -bool false "$component_plist"
      ((chinese_component_count += 1))
      ;;
    *)
      echo "Unexpected top-level bundle in installer payload: $component_path" >&2
      exit 65
      ;;
  esac
  ((component_index += 1))
done

if [[ "$chinese_component_count" -ne 1 ]]; then
  echo "Expected exactly one component for the input-method bundle." >&2
  exit 65
fi

component_package="$work_dir/Retongue-input-methods.pkg"
pkgbuild \
  --min-os-version 13.0 --compression latest \
  --root "$payload_root" \
  --component-plist "$component_plist" \
  --identifier com.tinypanda.pkg.Retongue.input-methods \
  --version "$full_version" \
  --install-location / \
  --ownership recommended \
  --scripts "$package_scripts" \
  "$component_package" >/dev/null

distribution_file="$work_dir/Distribution.xml"
/usr/bin/sed \
  -e "s/@ARCHITECTURE@/$architecture/g" \
  -e "s/@PACKAGE_VERSION@/$full_version/g" \
  "$distribution_template" > "$distribution_file"

product_resources="$work_dir/Resources"
/usr/bin/ditto "$resources_source" "$product_resources"
{
  echo "Retongue"
  echo
  /bin/cat "$project_dir/LICENSE"
  echo
  /bin/cat "$project_dir/THIRD_PARTY_NOTICES.md"
} > "$product_resources/License.txt"

productbuild_arguments=(
  --distribution "$distribution_file"
  --resources "$product_resources"
  --package-path "$work_dir"
)
if [[ -n "$installer_sign_identity" ]]; then
  productbuild_arguments+=(--sign "$installer_sign_identity")
fi
productbuild "${productbuild_arguments[@]}" "$staged_package" >/dev/null

pkgutil --expand-full "$staged_package" "$work_dir/expanded" >/dev/null
test -f "$work_dir/expanded/Distribution"
python3 "$project_dir/scripts/verify-universal.py" \
  "$work_dir/expanded/Retongue-input-methods.pkg/Payload/Library/Input Methods/Retongue.app"
distribution="$work_dir/expanded/Distribution"
test "$(xmllint --xpath 'string(//options/@hostArchitectures)' "$distribution")" = "$architecture"
test "$(xmllint --xpath 'string(//os-version/@min)' "$distribution")" = 13.0
test -f "$work_dir/expanded/Retongue-input-methods.pkg/Scripts/postinstall"

package_info="$work_dir/expanded/Retongue-input-methods.pkg/PackageInfo"
test "$(xmllint --xpath 'string(/pkg-info/@minimumSystemVersion)' "$package_info")" = 13.0
python3 "$project_dir/scripts/check-install-dictionaries.py" \
  "$work_dir/expanded/Retongue-input-methods.pkg/Scripts/postinstall"
package_relocatable=$(/usr/bin/xmllint \
  --xpath 'string(/pkg-info/@relocatable)' "$package_info")
if [[ "$package_relocatable" != false ]]; then
  echo "Installer component must be marked non-relocatable." >&2
  exit 65
fi

relocatable_bundle_count=$(/usr/bin/xmllint \
  --xpath 'count(/pkg-info/relocate/bundle)' "$package_info")
if [[ "$relocatable_bundle_count" != 0 ]]; then
  echo "Installer unexpectedly contains relocatable bundles." >&2
  exit 65
fi

bundle_count=$(/usr/bin/xmllint \
  --xpath "count(/pkg-info/bundle[@path='./Library/Input Methods/Retongue.app'])" \
  "$package_info")
upgrade_count=$(/usr/bin/xmllint \
  --xpath "count(/pkg-info/upgrade-bundle/bundle[@id='com.tinypanda.inputmethod.Retongue'])" \
  "$package_info")
if [[ "$bundle_count" != 1 || "$upgrade_count" != 1 ]]; then
  echo "Installer is missing the fixed Retongue bundle path or upgrade ID." >&2
  exit 65
fi

if [[ -n "$notarytool_profile" ]]; then
  if [[ -z "$installer_sign_identity" || "$app_sign_identity" == "-" ]]; then
    echo "Notarization requires CODE_SIGN_IDENTITY and INSTALLER_SIGN_IDENTITY." >&2
    exit 64
  fi
  echo "Submitting PKG SHA-256 $(/usr/bin/shasum -a 256 "$staged_package" | cut -d ' ' -f1)"
  /usr/bin/xcrun notarytool submit "$staged_package" \
    --keychain-profile "$notarytool_profile" --wait
  /usr/bin/xcrun stapler staple "$staged_package"
  /usr/bin/xcrun stapler validate "$staged_package"
fi

(
  cd "$work_dir"
  /usr/bin/shasum -a 256 "$package_filename"
) > "$staged_package.sha256"

/bin/mv "$staged_package.sha256" "$output_package.sha256"
/bin/mv "$staged_package" "$output_package"
(
  cd "$dist_dir"
  /usr/bin/shasum -a 256 -c "${package_filename}.sha256" >/dev/null
)

echo "$output_package"
echo "$output_package.sha256"
if [[ -z "$installer_sign_identity" ]]; then
  echo "Note: package is unsigned. Set INSTALLER_SIGN_IDENTITY for public distribution." >&2
fi
if [[ -z "$notarytool_profile" ]]; then
  echo "Note: package is not notarized. Set NOTARYTOOL_PROFILE after signing." >&2
fi
