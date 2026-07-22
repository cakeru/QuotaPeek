#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
EXPECTED_TAG="v$VERSION"
RELEASE_TAG="${RELEASE_TAG:-$EXPECTED_TAG}"

if [[ "$RELEASE_TAG" != "$EXPECTED_TAG" ]]; then
    print -u2 "Release tag $RELEASE_TAG does not match app version $VERSION."
    exit 1
fi

UNIVERSAL_BINARY=1 "$ROOT/Scripts/package_app.sh"

APP="$ROOT/dist/QuotaPeek.app"
ARCHIVE="$ROOT/dist/QuotaPeek-$VERSION.zip"
CHECKSUM="$ARCHIVE.sha256"
CASK="$ROOT/dist/quotapeek.rb"

ARCHITECTURES="$(lipo -archs "$APP/Contents/MacOS/AIUsageMenu")"
if [[ "$ARCHITECTURES" != *arm64* || "$ARCHITECTURES" != *x86_64* ]]; then
    print -u2 "Release binary is not universal: $ARCHITECTURES"
    exit 1
fi

if [[ "${NOTARIZE:-0}" == "1" ]]; then
    : "${APPLE_ID:?APPLE_ID is required for notarization}"
    : "${APPLE_TEAM_ID:?APPLE_TEAM_ID is required for notarization}"
    : "${APPLE_APP_PASSWORD:?APPLE_APP_PASSWORD is required for notarization}"

    NOTARY_ARCHIVE="$ROOT/dist/QuotaPeek-$VERSION-notary.zip"
    rm -f "$NOTARY_ARCHIVE"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$NOTARY_ARCHIVE"
    xcrun notarytool submit "$NOTARY_ARCHIVE" \
        --apple-id "$APPLE_ID" \
        --team-id "$APPLE_TEAM_ID" \
        --password "$APPLE_APP_PASSWORD" \
        --wait
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    rm -f "$NOTARY_ARCHIVE"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
rm -f "$ARCHIVE" "$CHECKSUM" "$CASK"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARCHIVE"

SHA256="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
print "$SHA256  ${ARCHIVE:t}" > "$CHECKSUM"
sed \
    -e "s/@VERSION@/$VERSION/g" \
    -e "s/@SHA256@/$SHA256/g" \
    "$ROOT/packaging/homebrew/quotapeek.rb.template" > "$CASK"

print "$ARCHIVE"
print "$CHECKSUM"
print "$CASK"
