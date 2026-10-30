#!/bin/bash
set -euo pipefail

# Build AppKit + the Rust static library without Node, a webview or downloaded dependencies.
project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
architecture="$(uname -m)"
case "$architecture" in
    arm64) rust_target="aarch64-apple-darwin" ;;
    x86_64) rust_target="x86_64-apple-darwin" ;;
    *) echo "Unsupported architecture: $architecture" >&2; exit 1 ;;
esac
# The installed Homebrew Rust standard library targets macOS 26. Match it so
# the bundle does not claim compatibility with systems its linked code exceeds.
export MACOSX_DEPLOYMENT_TARGET=26.0
export CARGO_TARGET_DIR="$project_root/build/rust"
app="$project_root/build/native/Diffr.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$project_root/build/swift-cache"
cargo build --manifest-path engine/Cargo.toml --release --locked --offline --target "$rust_target"
xcrun swiftc -O -whole-module-optimization -warnings-as-errors -swift-version 5 \
    -target "$architecture-apple-macosx26.0" \
    -module-cache-path "$project_root/build/swift-cache" \
    -import-objc-header native/DiffrBridge.h \
    native/Engine.swift native/Minimap.swift native/Editor.swift native/EditorMenu.swift native/App.swift native/main.swift \
    -L "$CARGO_TARGET_DIR/$rust_target/release" -ldiffr_engine \
    -framework AppKit -framework Foundation -framework Security \
    -o "$app/Contents/MacOS/Diffr"
cp native/Info.plist "$app/Contents/Info.plist"
cp native/Resources/Diffr.icns "$app/Contents/Resources/Diffr.icns"
codesign --force --sign - "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$project_root/build/native/Diffr.zip"
echo "Built $app"
