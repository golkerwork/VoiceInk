#!/bin/bash
# Builds My Whisper for public download: signed with your Developer ID, notarized by Apple,
# stapled, and packed in a DMG on your Desktop. Uses the same local-only build as Install.command.
#
# One-time setup:
#   1. A "Developer ID Application" certificate (developer.apple.com > Certificates, or Xcode >
#      Settings > Apple Accounts > Manage Certificates > + > Developer ID Application).
#   2. Notarization credentials saved in the keychain under the profile name below (`setup`).
#   3. The Developer ID key in its own keychain, locked with a password only you know
#      (`secure-key`). It locks again after 10 idle minutes and when the Mac sleeps, so no other
#      program can sign as you. Every release asks for that password once.
#
# Usage: ./scripts/mywhisper-release.sh setup        # once
#        ./scripts/mywhisper-release.sh secure-key   # once
#        ./scripts/mywhisper-release.sh              # every release (run it in Terminal)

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
# Always-open keychain of scripts/local-signing.sh. It is only for the self-made certificate of
# Install.command builds; the Developer ID key must not stay there.
SIGNING_KEYCHAIN="$HOME/Library/Keychains/mywhisper-signing.keychain-db"
SIGNING_PASSWORD_FILE="$HOME/.mywhisper/signing-password"
# Locked keychain for the Developer ID key (see secure-key).
RELEASE_KEYCHAIN="$HOME/Library/Keychains/mywhisper-release.keychain-db"
# Where the key and certificate files were made when the certificate was requested.
KEY_FILES_DIR="$HOME/.mywhisper/developer-id"
OPENSSL=/usr/bin/openssl

log() { printf '==> %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

# The private signing keychain locks again after a restart. Open it with its saved password so
# codesign never stops to ask for one.
unlock_signing_keychain() {
    [ -f "$SIGNING_KEYCHAIN" ] && [ -s "$SIGNING_PASSWORD_FILE" ] || return 0
    security unlock-keychain -p "$(cat "$SIGNING_PASSWORD_FILE")" "$SIGNING_KEYCHAIN" 2>/dev/null \
        || log "Could not unlock the My Whisper signing keychain; macOS may ask for a password while signing."
}

# Adds a keychain to the ones codesign searches, keeping the others.
add_to_search_list() {
    local keychain="$1" existing
    grep -q "$(basename "$keychain")" <<<"$(security list-keychains -d user)" && return 0
    existing=$(security list-keychains -d user | xargs)
    # shellcheck disable=SC2086
    security list-keychains -d user -s "$keychain" $existing
}

legacy_has_developer_id() {
    [ -f "$SIGNING_KEYCHAIN" ] \
        && grep -q "Developer ID Application" <<<"$(security find-identity -p codesigning "$SIGNING_KEYCHAIN" 2>/dev/null)"
}

# Asks for the release password, keeps the keychain open while this release runs (notarization can
# take a while), and locks it again when the script ends, also if it fails.
open_release_keychain() {
    [ -f "$RELEASE_KEYCHAIN" ] || fail "Your Developer ID key isn't protected yet. First run: ./scripts/mywhisper-release.sh secure-key"
    [ -t 0 ] || fail "Run this in Terminal: it asks for your release password."
    trap close_release_keychain EXIT
    log "Type your release password (nothing shows while you type), then press Return."
    local tries=0
    until security unlock-keychain "$RELEASE_KEYCHAIN"; do
        tries=$((tries + 1))
        [ "$tries" -lt 3 ] || fail "Wrong password 3 times. Nothing was signed."
        log "That didn't work. Try again."
    done
    security set-keychain-settings -l -u -t 3600 "$RELEASE_KEYCHAIN"
}

close_release_keychain() {
    security set-keychain-settings -l -u -t 600 "$RELEASE_KEYCHAIN" 2>/dev/null || true
    security lock-keychain "$RELEASE_KEYCHAIN" 2>/dev/null || true
}

# If secure-key stops before the new keychain has proven it can sign, remove it again so the step
# can simply be run once more. After that point the new keychain is never removed.
SECURE_CREATED=0
SECURE_KEEP=0
secure_key_cleanup() {
    if [ "$SECURE_CREATED" = 1 ] && [ "$SECURE_KEEP" != 1 ]; then
        security delete-keychain "$RELEASE_KEYCHAIN" 2>/dev/null || true
    fi
}

# One time: moves the Developer ID key out of the always-open keychain into its own keychain with a
# password you choose, then deletes the loose key file. Checks everything before removing anything.
secure_key() {
    [ -t 0 ] || fail "Run this in Terminal: it asks you to choose a password."
    [ ! -f "$RELEASE_KEYCHAIN" ] || fail "Already done: your Developer ID key is in its own locked keychain."
    local key="$KEY_FILES_DIR/devid.key" cert="$KEY_FILES_DIR/developerID_application.pem"
    local work password again identity hash
    [ -s "$key" ] || fail "Can't find the Developer ID key file ($key). Nothing was changed."
    work="$(mktemp -d)"
    trap 'secure_key_cleanup; rm -rf "${work:-}"' EXIT
    if [ ! -s "$cert" ]; then
        unlock_signing_keychain
        security find-certificate -c "Developer ID Application" -p "$SIGNING_KEYCHAIN" > "$work/cert.pem" 2>/dev/null || true
        cert="$work/cert.pem"
    fi
    [ -s "$cert" ] || fail "Can't find the Developer ID certificate. Nothing was changed."
    [ "$("$OPENSSL" x509 -in "$cert" -noout -pubkey)" = "$("$OPENSSL" pkey -in "$key" -pubout)" ] \
        || fail "The key file doesn't belong to the certificate. Nothing was changed."
    identity="$("$OPENSSL" x509 -in "$cert" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= //p')"
    [ -n "$identity" ] || identity="$(developer_identity)"
    case "$identity" in "Developer ID Application: "*) ;; *) fail "Unexpected certificate: $identity" ;; esac

    echo
    echo "Choose a release password. You'll type it every time you make a release."
    echo "Save it in your Passwords app. If you ever lose it, make a new certificate on developer.apple.com."
    while :; do
        read -r -s -p "Release password: " password; echo
        read -r -s -p "Type it again: " again; echo
        [ "$password" = "$again" ] || { echo "They don't match. Try again."; continue; }
        [ "${#password}" -ge 8 ] || { echo "Use at least 8 characters."; continue; }
        break
    done
    unset again

    log "Creating the locked keychain for your Developer ID key..."
    security create-keychain -p "$password" "$RELEASE_KEYCHAIN" || fail "Could not create the keychain."
    SECURE_CREATED=1
    security set-keychain-settings -l -u -t 600 "$RELEASE_KEYCHAIN"
    add_to_search_list "$RELEASE_KEYCHAIN" || fail "Could not add the keychain to the search list."

    local p12_pass
    p12_pass="$("$OPENSSL" rand -hex 16)"
    "$OPENSSL" pkcs12 -export -inkey "$key" -in "$cert" -name "$identity" \
        -out "$work/id.p12" -passout "pass:$p12_pass" >/dev/null 2>&1 || fail "Could not package the key."
    # -x: the key can never be exported again, not even by you.
    security import "$work/id.p12" -k "$RELEASE_KEYCHAIN" -f pkcs12 -P "$p12_pass" -x -T /usr/bin/codesign >/dev/null \
        || fail "Could not import the key."
    rm -f "$work/id.p12"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$RELEASE_KEYCHAIN" >/dev/null \
        || fail "Could not let codesign use the key."
    unset password p12_pass

    log "Testing a signature from the new keychain..."
    cp /usr/bin/true "$work/test-binary"
    codesign --force --sign "$identity" --keychain "$RELEASE_KEYCHAIN" --timestamp=none "$work/test-binary" \
        && codesign --verify "$work/test-binary" \
        || fail "The test signature failed. The old key was left where it was."
    SECURE_KEEP=1

    log "Removing the key from the always-open keychain and deleting the loose key file..."
    if legacy_has_developer_id; then
        unlock_signing_keychain
        while hash="$(security find-identity -p codesigning "$SIGNING_KEYCHAIN" 2>/dev/null \
                | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*/\1/p')" \
              && hash="${hash%%$'\n'*}" && [ -n "$hash" ]; do
            security delete-identity -Z "$hash" "$SIGNING_KEYCHAIN" >/dev/null \
                || fail "Could not remove the old copy ($hash). The new keychain works; tell Claude."
        done
    fi
    rm -P "$key"
    find "$KEY_FILES_DIR" -name '*.p12' -type f -exec rm -P {} + 2>/dev/null || true
    rm -rf "$work"
    security lock-keychain "$RELEASE_KEYCHAIN"
    trap - EXIT
    log "Done: \"$identity\" is now only in its own locked keychain."
}

developer_identity() {
    local found
    found="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application: .*\)".*/\1/p')" || true
    printf '%s\n' "${found%%$'\n'*}"
}

team_id_of() { sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$1"; }

setup() {
    local identity team apple_id
    unlock_signing_keychain
    identity="$(developer_identity)"
    if [ -z "$identity" ]; then
        identity="$(security find-identity -p codesigning 2>/dev/null \
            | sed -n 's/.*"\(Developer ID Application: .*\)".*/\1/p')" || true
        identity="${identity%%$'\n'*}"
    fi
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
        # Here-strings, not pipes: with pipefail, `cmd | grep -q` can report "no match" when grep
        # stops reading early, which would let a bad entitlement through.
        grep -q 'Mach-O' <<<"$(file -b "$file")" || continue
        if grep -Eq 'get-task-allow|disable-library-validation' \
            <<<"$(codesign -d --entitlements - --xml "$file" 2>/dev/null)"; then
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
    ! legacy_has_developer_id \
        || fail "Your Developer ID key is still in the always-open keychain. First run: ./scripts/mywhisper-release.sh secure-key"
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
        || fail "Notarization profile \"$NOTARY_PROFILE\" is missing. Run: ./scripts/mywhisper-release.sh setup"
    open_release_keychain
    identity="$(developer_identity)"
    [ -n "$identity" ] || fail "No Developer ID Application certificate in the release keychain."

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
    secure-key) secure_key ;;
    "") release ;;
    *) echo "Usage: $0 [setup|secure-key]" >&2; exit 2 ;;
esac
