#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

if [[ "${UNIVERSAL_BINARY:-0}" == "1" ]]; then
    swift build -c release --arch arm64 --arch x86_64 --scratch-path .build-universal
    BINARY="$ROOT/.build-universal/apple/Products/Release/AIUsageMenu"
else
    swift build -c release
    BINARY="$ROOT/.build/release/AIUsageMenu"
fi

APP="$ROOT/dist/QuotaPeek.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"
cp "$BINARY" "$MACOS/AIUsageMenu"
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/QuotaPeek.icns" "$RESOURCES/QuotaPeek.icns"
chmod +x "$MACOS/AIUsageMenu"

SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --deep --sign - "$APP"
else
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
echo "$APP"
