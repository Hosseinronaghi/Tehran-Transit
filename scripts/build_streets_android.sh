#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ndk="${ANDROID_NDK_HOME:-}"
if [[ ! -d "$ndk/toolchains/llvm" ]]; then
  ndk="$(find "$ANDROID_HOME/ndk" -mindepth 1 -maxdepth 1 -type d |sort -V |tail -1)"
fi
bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
rustup target add aarch64-linux-android
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$bin/aarch64-linux-android24-clang"
export RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384"
cargo build --manifest-path native/Cargo.toml --release --target aarch64-linux-android
path=android/app/src/main/jniLibs/arm64-v8a
mkdir -p "$path"
cp native/target/aarch64-linux-android/release/libraha_streets.so "$path/"
"$bin/llvm-nm" -D "$path/libraha_streets.so" |grep raha_path_v1
"$bin/llvm-nm" -D "$path/libraha_streets.so" |grep raha_transit_v1
