#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
VERSION=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$SCRIPT_DIR/Info.plist")
RELEASE_DIR="$PROJECT_DIR/Release"
PACKAGE_NAME="AutoWiFi-$VERSION"
STAGING_DIR=$(/usr/bin/mktemp -d "/private/tmp/autowifi-release.XXXXXX")

cleanup() {
    /bin/rm -rf "$STAGING_DIR"
}
trap cleanup EXIT INT TERM

[ -d "$PROJECT_DIR/Build/AutoWiFi.app" ] || {
    /bin/echo "找不到 Build/AutoWiFi.app，請先執行 build_menu_app.sh。" >&2
    exit 66
}

/usr/bin/codesign --verify --deep --strict "$PROJECT_DIR/Build/AutoWiFi.app"
/bin/mkdir -p "$STAGING_DIR/$PACKAGE_NAME/Build" "$RELEASE_DIR"
/usr/bin/ditto "$PROJECT_DIR/Build/AutoWiFi.app" "$STAGING_DIR/$PACKAGE_NAME/Build/AutoWiFi.app"
/usr/bin/ditto "$PROJECT_DIR/SourceCode" "$STAGING_DIR/$PACKAGE_NAME/SourceCode"
/usr/bin/ditto "$PROJECT_DIR/Config.example.plist" "$STAGING_DIR/$PACKAGE_NAME/Config.example.plist"
/usr/bin/ditto "$PROJECT_DIR/README.md" "$STAGING_DIR/$PACKAGE_NAME/README.md"
/usr/bin/ditto "$PROJECT_DIR/LICENSE" "$STAGING_DIR/$PACKAGE_NAME/LICENSE"
/bin/chmod +x "$STAGING_DIR/$PACKAGE_NAME/SourceCode/"*.sh "$STAGING_DIR/$PACKAGE_NAME/SourceCode/autowifi-network"
/bin/rm -f "$RELEASE_DIR/$PACKAGE_NAME.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$STAGING_DIR/$PACKAGE_NAME" "$RELEASE_DIR/$PACKAGE_NAME.zip"
/bin/echo "Created $RELEASE_DIR/$PACKAGE_NAME.zip"
