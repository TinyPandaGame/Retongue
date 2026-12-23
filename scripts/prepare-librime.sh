#!/bin/zsh
set -euo pipefail

# Use the same macOS 26 ARM64 bottle on newer systems, without installing plugins.
project_dir=${0:A:h:h}
prefix="$project_dir/.build/librime"
archive="$project_dir/.build/homebrew/librime-1.17.0_1.arm64_tahoe.bottle.tar.gz"
# Homebrew/homebrew-core, Formula/lib/librime.rb at 5d1a20ca.
sha=3bca671c0df02b7255a016b10730cf2b21dcceaf4e592b5f97ae96cbce12baf0
if [[ -f "$prefix/include/rime_api.h" && -f "$prefix/lib/librime.dylib" ]] &&
   [[ "$(otool -D "$prefix/lib/librime.dylib" | tail -1)" == "$prefix/lib/librime.1.dylib" ]]; then
  exit 0
fi
mkdir -p "${archive:h}" "$prefix"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 2 --remove-on-error -H 'Authorization: Bearer QQ==' \
    "https://ghcr.io/v2/homebrew/core/librime/blobs/sha256:$sha" -o "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$prefix" --strip-components 2 \
  librime/1.17.0_1/{LICENSE,include,lib/librime{,.1,.1.17.0}.dylib}
lib="$prefix/lib/librime.1.17.0.dylib"
chmod u+w "$lib"
codesign --remove-signature "$lib"
typeset -a changes
changes=(-id "$prefix/lib/librime.1.dylib")
while read -r dep; do
  resolved="/opt/homebrew/${dep#@@HOMEBREW_PREFIX@@/}"
  if [[ ! -f "$resolved" ]]; then
    echo "找不到 $resolved，请运行 brew install opencc leveldb gflags glog yaml-cpp" >&2
    exit 1
  fi
  changes+=(-change "$dep" "$resolved")
done < <(otool -L "$lib" | awk 'NR > 2 && $1 ~ /^@@HOMEBREW_PREFIX@@/ {print $1}')
install_name_tool "${changes[@]}" "$lib"
codesign --force --sign - "$lib"
