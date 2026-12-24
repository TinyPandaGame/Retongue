#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export MACOSX_DEPLOYMENT_TARGET=13.0
./scripts/prepare-librime.sh
for target in x86_64-apple-darwin aarch64-apple-darwin; do
  if ! rustup target list --installed | grep -qx "$target"; then
    rustup target add "$target"
  fi
done
# Rust panic locations may otherwise expose the packager's Cargo home.
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=/build/user"$'\x1f'"--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/build/cargo"

cargo build --manifest-path Core/Cargo.toml --locked --release --lib \
  --target aarch64-apple-darwin --target x86_64-apple-darwin
lipo -create Core/target/{aarch64,x86_64}-apple-darwin/release/libdsime.a \
  -output .build/universal/libdsime.a
case "$(lipo -archs .build/universal/libdsime.a)" in
  "arm64 x86_64"|"x86_64 arm64") ;;
  *) echo "Expected a Universal 2 binary." >&2; exit 65 ;;
esac
