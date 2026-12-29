#!/bin/bash
# Builds My Whisper for public download: signed with your Developer ID, notarized by Apple,
# stapled, and packed in a DMG on your Desktop. Uses the same local-only build as Install.command.
#
# One-time setup (see `./scripts/mywhisper-release.sh setup`):
#   1. A "Developer ID Application" certificate, either in the private My Whisper signing keychain
#      (no login keychain password needed) or in your login keychain (Xcode > Settings >
#      Apple Accounts > Manage Certificates > + > Developer ID Application).
#   2. Notarization credentials saved in the keychain under the profile name below.
#
# Usage: ./scripts/mywhisper-release.sh setup   # once
#        ./scripts/mywhisper-release.sh         # every release

set -euo pipefail
cd "$(dirname "$0")/.."

NOTARY_PROFILE="${MYWHISPER_NOTARY_PROFILE:-MyWhisper-Notary}"
# The public download uses stricter entitlements than Install.command builds: library validation
# stays on, because every part of the app is signed with the same Developer ID.
ENTITLEMENTS="$PWD/VoiceInk/VoiceInk.release.entitlements"
WORK_DIR="$PWD/.release-build"
APP_NAME="VoiceInk.app"            # what make local produces
PUBLIC_APP_NAME="My Whisper.app"   # what people see in the DMG and Applications
VOLUME_NAME="My Whisper"
# Same private keychain as scripts/local-signing.sh.
SIGNING_KEYCHAIN="$HOME/Library/Keychains/mywhisper-signing.keychain-db"
SIGNING_PASSWORD_FILE="$HOME/.mywhisper/signing-password"

log() { printf '==> %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

# The private signing keychain locks again after a restart. Open it with its saved password so
# codesign never stops to ask for one.
unlock_signing_keychain() {
    [ -f "$SIGNING_KEYCHAIN" ] && [ -s "$SIGNING_PASSWORD_FILE" ] || return 0
    security unlock-keychain -p "$(cat "$SIGNING_PASSWORD_FILE")" "$SIGNING_KEYCHAIN" 2>/dev/null \
        || log "Could not unlock the My Whisper signing keychain; macOS may ask for a password while signing."
}

developer_identity() {
    security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application: .*\)".*/\1/p' | head -1
}

team_id_of() { sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$1"; }

setup() {
    local identity team apple_id
    unlock_signing_keychain
    identity="$(developer_identity)"
    [ -n "$identity" ] || fail "No \"Developer ID Application\" certificate found. In Xcode: Settings > Apple Accounts > your Apple ID > Manage Certificates > + > Developer ID Application. Then run this again."
    team="$(team_id_of "$identity")"
    log "Found: $identity"
    printf 'Your Apple ID email: '
    read -r apple_id
    [ -n "$apple_id" ] || fail "Apple ID is required"
    echo "Now paste the app-specific password from appleid.apple.com (Sign-In and Security > App-Specific Passwords)."
    xcrun notarytool store-credentials "$NOTARY_PROFILE" --apple-id "$apple_id" --team-id "$team" --validate
    log "Saved notarization profile \"$NOTARY_PROFILE\". You can now run ./scripts/mywhisper-release.sh"
}

sign_app() {
    local app="$1" identity="$2" xpc
    # Nested code first, keeping each part's own identifier and entitlements, then the app itself.
    codesign --force --deep --options runtime --timestamp \
        --preserve-metadata=identifier,entitlements,flags --sign "$identity" "$app"
    # The app's own helper (VoiceInkRefineXPC) is built with the app's entitlements. It needs none of
    # them (no microphone, screen or debugger access), so sign it again with no entitlements at all.
    for xpc in "$app"/Contents/XPCServices/*.xpc; do
        [ -d "$xpc" ] || continue
        codesign --force --options runtime --timestamp --sign "$identity" "$xpc"
    done
    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" --sign "$identity" "$app"
    codesign --verify --deep --strict --verbose=2 "$app"
    check_entitlements "$app"
}

# Stops the release if any program in the app can be attached to by a debugger (get-task-allow,
# which Apple's notarization also rejects) or may load code signed by someone else.
check_entitlements() {
    local app="$1" file bad=0
    while IFS= read -r -d '' file; do
        file -b "$file" | grep -q 'Mach-O' || continue
        if codesign -d --entitlements - --xml "$file" 2>/dev/null \
            | grep -Eq 'get-task-allow|disable-library-validation'; then
            printf 'error: %s has a debug or unsigned-code entitlement\n' "${file#"$app"/}" >&2
            bad=1
        fi
    done < <(find "$app" -type f -perm -u+x -print0)
    [ "$bad" -eq 0 ] || fail "Unsafe entitlements found (listed above). Nothing was sent to Apple."
    log "Entitlements check passed: no debug or unsigned-code settings."
}

notarize() {
    local file="$1"
    log "Sending $(basename "$file") to Apple for notarization (usually 2-15 minutes)..."
    xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait \
        | tee "$WORK_DIR/notary.log"
    grep -q "status: Accepted" "$WORK_DIR/notary.log" || {
        id="$(sed -n 's/^ *id: //p' "$WORK_DIR/notary.log" | head -1)"
        [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true
        fail "Apple did not accept $(basename "$file"). The reasons are printed above."
    }
}

release() {
    local identity version dmg
    unlock_signing_keychain
    identity="$(developer_identity)"
    [ -n "$identity" ] || fail "No Developer ID Application certificate. Run: ./scripts/mywhisper-release.sh setup"
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || fail "Notarization profile \"$NOTARY_PROFILE\" is missing. Run: ./scripts/mywhisper-release.sh setup"

    log "Building (several minutes)..."
    LOCAL_CODESIGN_IDENTITY="-" make local
    rm -rf "$WORK_DIR" && mkdir -p "$WORK_DIR"
    ditto "$HOME/Downloads/$APP_NAME" "$WORK_DIR/$APP_NAME"
    rm -rf "$HOME/Downloads/$APP_NAME"
    local app="$WORK_DIR/$APP_NAME"

    log "Signing with $identity"
    sign_app "$app" "$identity"

    ditto -c -k --keepParent "$app" "$WORK_DIR/app.zip"
    notarize "$WORK_DIR/app.zip"
    xcrun stapler staple "$app"

    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
    dmg="$HOME/Desktop/MyWhisper-$version.dmg"
    log "Making $dmg"
    local stage="$WORK_DIR/dmg"
    mkdir -p "$stage"
    ditto "$app" "$stage/$PUBLIC_APP_NAME"
    ln -s /Applications "$stage/Applications"
    rm -f "$dmg"
    hdiutil create -volname "$VOLUME_NAME" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
    codesign --force --timestamp --sign "$identity" "$dmg"
    notarize "$dmg"
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg" || true
    spctl --assess --type execute --verbose=2 "$app"

    log "Done: $dmg is signed, notarized and ready to upload."
}

case "${1:-}" in
    setup) setup ;;
    "") release ;;
    *) echo "Usage: $0 [setup]" >&2; exit 2 ;;
esac
