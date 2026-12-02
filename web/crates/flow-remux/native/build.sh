#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <output-directory>" >&2
  exit 2
fi
native_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
output_dir="$(cd "$1" && pwd)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

host_target="$(rustc -vV | sed -n 's/^host: //p')"
apple_targets=(aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-tvos aarch64-apple-tvos-sim)
for target in "$host_target" "${apple_targets[@]}"; do
  cargo rustc --manifest-path "$native_dir/../Cargo.toml" --locked --release \
    --target-dir "$build_dir" --target "$target" --lib --features native-preview --crate-type staticlib
done

mkdir -p "$build_dir/headers"
cp "$native_dir/marquee_remux_preview.h" "$build_dir/headers/"

xcrun swiftc -O -import-objc-header "$native_dir/marquee_remux_preview.h" \
  "$native_dir/Preview.swift" "$build_dir/$host_target/release/libflow_remux.a" \
  -o "$output_dir/remux-preview"

libraries=()
for target in "${apple_targets[@]}"; do
  libraries+=(-library "$build_dir/$target/release/libflow_remux.a" -headers "$build_dir/headers")
done
xcodebuild -create-xcframework "${libraries[@]}" -output "$output_dir/MarqueeRemuxPreview.xcframework"
