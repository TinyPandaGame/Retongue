#!/bin/zsh
set -euo pipefail

# The pinned universal Rime runtime uses only libc++ and libSystem.
project_dir=${0:A:h:h}
app=${1:?Expected Retongue.app}
binary="$app/Contents/MacOS/RetongueIME"
frameworks="$app/Contents/Frameworks"
mkdir -p "$frameworks"
cp -L "$project_dir/.build/universal/runtime/lib/librime.1.dylib" "$frameworks/librime.1.dylib"
chmod u+w "$frameworks/librime.1.dylib"

# Xcode includes local Swift and package search paths. Strip them on both slices.
typeset -a changes
changes=(-add_rpath '@executable_path/../Frameworks')
while IFS= read -r entry; do
  case "$entry" in
    @loader_path|/usr/lib/swift) ;;
    *) changes+=(-delete_rpath "$entry") ;;
  esac
done < <(otool -arch arm64 -l "$binary" | sed -nE 's/^[[:space:]]*path (.*) \(offset [0-9]+\)$/\1/p')
codesign --remove-signature "$binary" 2>/dev/null || true
install_name_tool "${changes[@]}" "$binary"
# Keep symbol files in the build directory, outside the distributed app.
strip -S -x "$binary"
