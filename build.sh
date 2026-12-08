#!/bin/bash
#
# Builds, signs with Developer ID, notarizes and staples the About This Mac .dmg installers.
#
# Usage:
#   ./build.sh            # universal (default)
#   ./build.sh arm64      # a single architecture (arm64 | x86_64 | universal)
#   ./build.sh all        # arm64, x86_64 and universal
#
# BEFORE THE FIRST RUN — one-time setup for signing and notarization:
#
#   1. Install the "Developer ID Application" certificate of the team in the login keychain
#      (Xcode > Settings > Accounts > Manage Certificates). Check it with:
#        security find-identity -v -p codesigning
#
#   2. Create the notarization keychain profile "AC_PASSWORD" with an app-specific password
#      generated at https://account.apple.com (Sign-In and Security > App-Specific Passwords):
#        xcrun notarytool store-credentials "AC_PASSWORD" --apple-id "<your Apple ID>" --team-id ER43ZD2S4U
#      Check it with:
#        xcrun notarytool history --keychain-profile "AC_PASSWORD"
#
#   The script checks both before building and stops if either one is missing.
#
# Environment overrides:
#   SIGN_IDENTITY=""          build unsigned, skip notarization (e.g. no Developer ID account)
#   SIGN_IDENTITY="..."       sign with another Developer ID Application identity
#   TEAM_ID="..."             Apple Developer team ID matching SIGN_IDENTITY
#   NOTARY_PROFILE="..."      use another notarytool keychain profile
#
# Requirements: Xcode (macOS 15 SDK), Python 3 with dmgbuild.
#
set -euo pipefail

# Developer ID signing + notarization.
# Both values can be overridden from the environment; set SIGN_IDENTITY="" to build unsigned.
TEAM_ID="${TEAM_ID:-ER43ZD2S4U}"
SIGN_IDENTITY="${SIGN_IDENTITY-Developer ID Application: Emilio Perez Egido (ER43ZD2S4U)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-AC_PASSWORD}"

# Pull requests on CI never have access to the certificate: always build unsigned there.
if [ "${GITHUB_EVENT_NAME:-}" = "pull_request" ]; then
    SIGN_IDENTITY=""
fi

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
XCODE_DIR="$PROJECT_DIR/Xcode-project"
APP_NAME="About This Mac"
SCHEME_NAME="About This Mac"
BUILD_DIR="$PROJECT_DIR/Build"

REQUESTED_ARCH="${1:-${MACSENSE_ARCH:-universal}}"
case "$REQUESTED_ARCH" in
    all)                     TARGETS=("arm64" "x86_64" "universal") ;;
    arm64|x86_64|universal)  TARGETS=("$REQUESTED_ARCH") ;;
    *)
        echo "❌ Unknown architecture: $REQUESTED_ARCH (use arm64, x86_64, universal or all)" >&2
        exit 1
        ;;
esac

if [ -n "$SIGN_IDENTITY" ]; then
    # Fail early (before minutes of building) if signing or notarization can't work.
    if ! security find-identity -v -p codesigning | grep -qF "\"$SIGN_IDENTITY\""; then
        echo "❌ Signing identity not found in the keychain: $SIGN_IDENTITY" >&2
        exit 1
    fi
    if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
        echo "❌ Notary keychain profile \"$NOTARY_PROFILE\" not found or not valid." >&2
        echo "   Create it once with:" >&2
        echo "   xcrun notarytool store-credentials \"$NOTARY_PROFILE\" --apple-id <your Apple ID> --team-id $TEAM_ID" >&2
        exit 1
    fi
    echo "🔐 Signing with: $SIGN_IDENTITY"
else
    echo "⚠️  SIGN_IDENTITY is empty: building UNSIGNED (no notarization)."
fi

mkdir -p "$BUILD_DIR"
BUILT_DMGS=()
LAST_VERSION="0.0.1"

build_target() {
    local MACSENSE_ARCH="$1"
    local ARCHS_FLAG

    if [ "$MACSENSE_ARCH" = "universal" ]; then
        ARCHS_FLAG="arm64 x86_64"
    else
        ARCHS_FLAG="$MACSENSE_ARCH"
    fi

    local ARCHIVE_PATH="$BUILD_DIR/${APP_NAME}-${MACSENSE_ARCH}.xcarchive"
    local EXPORT_DIR="$BUILD_DIR/${MACSENSE_ARCH}"
    local APP_BUNDLE="$EXPORT_DIR/${APP_NAME}.app"
    local BG_TIFF="$BUILD_DIR/dmg_background_${MACSENSE_ARCH}.tiff"

    rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$BG_TIFF"

    echo ""
    echo "=================================================================="
    echo "🚀 [1/3] Archiving $APP_NAME ($MACSENSE_ARCH -> [$ARCHS_FLAG])..."
    echo "=================================================================="
    
    # Xcode signs every target (app + FanHelper) itself, with the project's entitlements,
    # Hardened Runtime and a secure timestamp: everything notarization requires.
    # Re-signing afterwards with `codesign --deep` would drop the app's entitlements.
    # (Only Sparkle's nested helpers are re-signed afterwards, see step 2.)
    local SIGN_FLAGS
    if [ -n "$SIGN_IDENTITY" ]; then
        SIGN_FLAGS=(
            CODE_SIGN_STYLE=Manual
            CODE_SIGN_IDENTITY="$SIGN_IDENTITY"
            DEVELOPMENT_TEAM="$TEAM_ID"
            PROVISIONING_PROFILE_SPECIFIER=""
            ENABLE_HARDENED_RUNTIME=YES
            CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
            OTHER_CODE_SIGN_FLAGS="--timestamp"
        )
    else
        SIGN_FLAGS=(
            CODE_SIGN_STYLE=Manual
            CODE_SIGN_IDENTITY=""
            CODE_SIGNING_REQUIRED=NO
            CODE_SIGNING_ALLOWED=NO
            DEVELOPMENT_TEAM=""
        )
    fi

    xcodebuild archive \
      -project "$XCODE_DIR/${APP_NAME}.xcodeproj" \
      -scheme "$SCHEME_NAME" \
      -configuration Release \
      -archivePath "$ARCHIVE_PATH" \
      ARCHS="$ARCHS_FLAG" \
      ONLY_ACTIVE_ARCH=NO \
      SKIP_INSTALL=NO \
      "${SIGN_FLAGS[@]}" \
      -quiet

    echo "📦 [2/3] Extracting the app and checking its settings..."
    mkdir -p "$EXPORT_DIR"
    cp -R "$ARCHIVE_PATH/Products/Applications/${APP_NAME}.app" "$APP_BUNDLE"

    local APP_VERSION
    APP_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "0.0.1")
    LAST_VERSION="$APP_VERSION"
    local DMG_PATH="$BUILD_DIR/${APP_NAME}-v${APP_VERSION}-${MACSENSE_ARCH}.dmg"

    rm -f "$BUILD_DIR/${APP_NAME}-"*"-${MACSENSE_ARCH}.dmg" "$BUILD_DIR/${APP_NAME}-${MACSENSE_ARCH}.dmg"

    echo "   • Version:   v$APP_VERSION"
    echo -n "   • MacSense:  "
    lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

    local HELPER_PATH
    HELPER_PATH=$(find "$APP_BUNDLE/Contents" -type f -perm +111 -name "*FanHelper" | head -n 1 || true)
    if [ -n "$HELPER_PATH" ]; then
        echo -n "   • FanHelper: "
        lipo -archs "$HELPER_PATH"
    fi

    if [ -n "$SIGN_IDENTITY" ]; then
        # Xcode signs Sparkle.framework itself but leaves its nested helpers (Autoupdate,
        # Updater.app and the XPC services) with Sparkle's ad hoc signature, which
        # notarization rejects. Re-sign them inside-out with Developer ID, then the
        # framework, then the app (keeping the app's entitlements and flags).
        local SPARKLE="$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
        if [ -d "$SPARKLE" ]; then
            echo "🔏 Re-signing Sparkle.framework helpers..."
            local SPARKLE_B="$SPARKLE/Versions/B"
            local CS=(codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY")
            "${CS[@]}" "$SPARKLE_B/XPCServices/Installer.xpc"
            "${CS[@]}" --preserve-metadata=entitlements "$SPARKLE_B/XPCServices/Downloader.xpc"
            "${CS[@]}" "$SPARKLE_B/Autoupdate"
            "${CS[@]}" "$SPARKLE_B/Updater.app"
            "${CS[@]}" "$SPARKLE"
            "${CS[@]}" --preserve-metadata=entitlements,requirements,flags,runtime "$APP_BUNDLE"
        fi

        echo "🔐 Checking the Developer ID signature..."
        codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

        # Every Mach-O in the bundle must carry Developer ID + Hardened Runtime + timestamp,
        # and none may have get-task-allow, or notarization will reject the upload.
        local BIN
        while IFS= read -r BIN; do
            file -b "$BIN" | grep -q "Mach-O" || continue
            local INFO
            INFO=$(codesign -dvvv "$BIN" 2>&1)
            if ! grep -qF "Authority=$SIGN_IDENTITY" <<< "$INFO" \
               || ! grep -q "flags=.*runtime" <<< "$INFO" \
               || ! grep -q "^Timestamp=" <<< "$INFO"; then
                echo "❌ Not signed for notarization: $BIN" >&2
                exit 1
            fi
            if codesign -d --entitlements - "$BIN" 2>/dev/null | grep -q "get-task-allow"; then
                echo "❌ get-task-allow entitlement present: $BIN" >&2
                exit 1
            fi
        done < <(find "$APP_BUNDLE/Contents" -type f -perm +111)
        echo "   • Signature OK (Developer ID, Hardened Runtime, timestamp)"
    fi

    echo "📦 [3/3] Creating the disk image (.dmg)..."
    swift "$PROJECT_DIR/Scripts/generate_dmg_background.swift" \
      "$BG_TIFF" \
      "$APP_VERSION" \
      "$MACSENSE_ARCH" \
      "$APP_BUNDLE"

    dmgbuild \
      -s "$PROJECT_DIR/Scripts/dmg_settings.py" \
      -D app="$APP_BUNDLE" \
      -D background="$BG_TIFF" \
      -D volume_name="$APP_NAME" \
      "$APP_NAME" \
      "$DMG_PATH"

    if [ -n "$SIGN_IDENTITY" ]; then
        echo "🔏 Signing the disk image (.dmg)..."
        codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"

        echo "☁️ Submitting to Apple for notarization..."
        xcrun notarytool submit "$DMG_PATH" \
          --keychain-profile "$NOTARY_PROFILE" \
          --wait

        echo "📎 Stapling the notarization ticket..."
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"

        echo "🛡 Checking Gatekeeper..."
        spctl -a -t open --context context:primary-signature -v "$DMG_PATH"
        spctl -a -t exec -vv "$APP_BUNDLE"
    fi

    rm -rf "$ARCHIVE_PATH" "$BG_TIFF"
    BUILT_DMGS+=("$DMG_PATH")
    echo "✅ Build ($MACSENSE_ARCH) finished: $DMG_PATH"
}

for target in "${TARGETS[@]}"; do
    build_target "$target"
done

# Release notes template for GitHub, in English and Russian. __VER__ is replaced below
# and the SHA-256 of every built DMG is appended at the end.
NOTES_FILE="$BUILD_DIR/RELEASE_NOTES.md"
cat << 'NOTES' > "$NOTES_FILE"
# About This Mac v__VER__

🇬🇧 **English** · 🇷🇺 **Русский** (below / ниже)

## What's new
* Added / improved: *(describe the key changes in this release)*
* Fixed: *(list the bugs that were fixed)*

## Which file to download
* **`About This Mac-v__VER__-arm64.dmg`** — for Macs with Apple Silicon chips (M1 / M2 / M3 / M4 and newer)
* **`About This Mac-v__VER__-x86_64.dmg`** — for Macs with Intel processors
* **`About This Mac-v__VER__-universal.dmg`** — universal version (works on any Mac)

## Installation
1. Open the downloaded `.dmg` and drag **About This Mac** into the **Applications** folder.
2. The app is signed with Developer ID and notarized by Apple: it opens normally, with no Gatekeeper warnings.

---

## Что нового
* Добавлено / улучшено: *(опишите ключевые изменения этого релиза)*
* Исправлено: *(укажите исправленные ошибки)*

## Какой файл скачать
* **`About This Mac-v__VER__-arm64.dmg`** — для Mac на чипах Apple Silicon (M1 / M2 / M3 / M4 и новее)
* **`About This Mac-v__VER__-x86_64.dmg`** — для Mac на процессорах Intel
* **`About This Mac-v__VER__-universal.dmg`** — универсальная версия (подходит для любых Mac)

## Установка
1. Откройте скачанный `.dmg` и перетащите **About This Mac** в папку **Программы (Applications)**.
2. Приложение подписано сертификатом Developer ID и нотаризовано Apple: оно открывается обычным образом, без предупреждений Gatekeeper.

---

## Checksums / Контрольные суммы (SHA-256)
~~~text
NOTES

sed -i "" "s/__VER__/$LAST_VERSION/g" "$NOTES_FILE"

# List only the DMGs that were actually built.
for arch in arm64 x86_64 universal; do
    if [[ " ${TARGETS[*]} " != *" $arch "* ]]; then
        sed -i "" "/-v${LAST_VERSION}-${arch}\.dmg/d" "$NOTES_FILE"
    fi
done

for dmg in "${BUILT_DMGS[@]}"; do
    if [ -f "$dmg" ]; then
        shasum -a 256 "$dmg" | awk -F/ '{print $1 " " $NF}' >> "$NOTES_FILE"
    fi
done

echo '~~~' >> "$NOTES_FILE"

echo ""
echo "🎉 All requested builds finished successfully!"
echo "   • Folder:       $BUILD_DIR"
echo "   • GitHub Notes: $NOTES_FILE"
