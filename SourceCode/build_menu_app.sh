#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_DIR="$PROJECT_DIR/Build"
APP_DIR="$BUILD_DIR/AutoWiFi.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
mkdir -p "$BUILD_DIR/ModuleCache"

/usr/bin/ditto "$SCRIPT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"

/usr/bin/swiftc \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    -framework Cocoa \
    -framework CoreWLAN \
    -framework Security \
    "$SCRIPT_DIR/AutoWiFi.swift" \
    -o "$MACOS_DIR/AutoWiFi"

/usr/bin/codesign --force --deep --sign - "$APP_DIR"
/usr/bin/plutil -lint "$CONTENTS_DIR/Info.plist"
/bin/echo "Built $APP_DIR"
