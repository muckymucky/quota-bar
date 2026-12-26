#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
CACHE_DIR="$BUILD_DIR/cache"
APP_BUNDLE="$BUILD_DIR/QuotaBar.app"
EXECUTABLE="$APP_BUNDLE/Contents/MacOS/QuotaBar"
TARGET="$(uname -m)-apple-macos15.0"

mkdir -p "$CACHE_DIR"

build_app() {
    mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
    cp "$ROOT_DIR/Sources/App/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

    swiftc \
        -target "$TARGET" \
        -swift-version 6 \
        -O \
        -module-cache-path "$CACHE_DIR" \
        -framework AppKit \
        -framework SwiftUI \
        -framework ServiceManagement \
        -o "$EXECUTABLE" \
        "$ROOT_DIR"/Sources/Core/*.swift \
        "$ROOT_DIR"/Sources/App/*.swift

    codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1
    echo "Built $APP_BUNDLE"
}

run_tests() {
    local test_bin="$BUILD_DIR/QuotaBarTests"
    swiftc \
        -target "$TARGET" \
        -swift-version 6 \
        -module-cache-path "$CACHE_DIR" \
        -o "$test_bin" \
        "$ROOT_DIR"/Sources/Core/*.swift \
        "$ROOT_DIR/Tests/main.swift"

    (cd "$ROOT_DIR" && "$test_bin")
}

install_app() {
    build_app
    osascript -e 'tell application id "uk.jackmucky.quotabar" to quit' >/dev/null 2>&1 || true
    pkill -x QuotaBar >/dev/null 2>&1 || true
    sleep 0.5
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/QuotaBar.app"
    cp -R "$APP_BUNDLE" "$HOME/Applications/QuotaBar.app"
    echo "Installed to $HOME/Applications/QuotaBar.app"
}

case "${1:-build}" in
    build)
        build_app
        ;;
    test)
        run_tests
        ;;
    install)
        install_app
        ;;
    *)
        echo "Usage: $0 [build|test|install]" >&2
        exit 2
        ;;
esac
