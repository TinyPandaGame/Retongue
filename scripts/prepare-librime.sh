#!/bin/zsh
set -euo pipefail

# Both release archives are built from rime/librime 1.17.0 (33e7814).
# Extract only the ABI, runtime and matching OpenCC data. No plugin directory.
project_dir=${0:A:h:h}
cache="$project_dir/.build/universal"
mkdir -p "$cache"
cd "$cache"
fetch() {
  local file=$1-33e7814-macOS-universal.tar.bz2 sha=$2
  if [[ ! -f "$file" ]]; then
    curl --fail --location --retry 3 --remove-on-error \
      "https://github.com/rime/librime/releases/download/1.17.0/$file" -o "$file"
  fi
  echo "$sha  $file" | shasum -a 256 -c - >&2
}

fetch rime 11d8dc663c6ec06d5ccb6111ba664a9e7b631b703ac6acd07cffbac664021850
fetch rime-deps dfe6047e87be271963d7466bd1a6e3d9e660c30e5e73e4bb94e8782c0a6ac8df
mkdir -p runtime
tar -xjf rime-33e7814-macOS-universal.tar.bz2 -C runtime --strip-components 1 \
  dist/include dist/lib/librime{,.1,.1.17.0}.dylib
tar -xjf rime-deps-33e7814-macOS-universal.tar.bz2 -C runtime bin/opencc share/opencc
case "$(lipo -archs runtime/lib/librime.1.dylib)" in
  "arm64 x86_64"|"x86_64 arm64") ;;
  *) echo "Expected a Universal 2 binary." >&2; exit 65 ;;
esac
