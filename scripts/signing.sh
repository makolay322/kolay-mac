#!/bin/sh
# Code signing identity for Kolay Mac releases, kept in its own keychain under
# ~/.config/kolay-mac. Only needed to BUILD releases; installing and updating
# the apps on another Mac needs no key.
#
#   scripts/signing.sh create            make a new identity (first Mac only)
#   scripts/signing.sh export <file>     passphrase-protected backup
#   scripts/signing.sh import <file>     restore the backup on a new Mac
set -e
NAME="Kolay Mac Signing"
DIR="$HOME/.config/kolay-mac"
KEYCHAIN="$DIR/signing.keychain-db"
P12="$DIR/identity.p12"
SECRET="$DIR/keychain-password"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

refuse_existing() {
    if [ -e "$P12" ]; then echo "An identity already exists in $DIR" >&2; exit 1; fi
}

prepare() {
    mkdir -p "$DIR" && chmod 700 "$DIR"
    [ -s "$SECRET" ] || (umask 077; openssl rand -hex 24 > "$SECRET")
}

# Loads $P12 into the dedicated keychain so codesign can use it without prompts.
load() {
    pass="$(cat "$SECRET")"
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
    security create-keychain -p "$pass" "$KEYCHAIN"
    security set-keychain-settings "$KEYCHAIN"
    security unlock-keychain -p "$pass" "$KEYCHAIN"
    security import "$P12" -k "$KEYCHAIN" -P "$pass" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$KEYCHAIN" >/dev/null
    # codesign only finds identities in keychains on the search list.
    security list-keychains -d user | tr -d '" ' | grep -qx "$KEYCHAIN" || {
        existing="$(security list-keychains -d user | sed 's/^ *"//; s/"$//')"
        IFS='
'
        security list-keychains -d user -s $existing "$KEYCHAIN"
        unset IFS
    }
}

case "$1" in
create)
    refuse_existing
    prepare
    work="$(mktemp -d)"
    openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -subj "/CN=$NAME" \
        -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
        -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
    (umask 077; openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$NAME" \
        -passout "file:$SECRET" -out "$P12")
    cp "$work/cert.pem" "$ROOT/scripts/signing-cert.pem"
    rm "$work/key.pem" "$work/cert.pem" && rmdir "$work"
    load
    ;;
export)
    out="${2:?usage: signing.sh export <file>}"
    printf 'Passphrase for the backup: ' >&2; stty -echo; read -r backup; stty echo; echo >&2
    [ -n "$backup" ] || { echo "empty passphrase" >&2; exit 1; }
    (umask 077; openssl pkcs12 -in "$P12" -passin "file:$SECRET" -nodes 2>/dev/null |
        BACKUP="$backup" openssl pkcs12 -export -name "$NAME" -passout env:BACKUP -out "$out")
    echo "Saved $out. Keep it and its passphrase somewhere private (never in the repository)."
    ;;
import)
    in="${2:?usage: signing.sh import <file>}"
    refuse_existing
    prepare
    printf 'Passphrase of the backup: ' >&2; stty -echo; read -r backup; stty echo; echo >&2
    (umask 077; BACKUP="$backup" openssl pkcs12 -in "$in" -passin env:BACKUP -nodes 2>/dev/null |
        openssl pkcs12 -export -name "$NAME" -passout "file:$SECRET" -out "$P12")
    load
    ;;
*)
    sed -n '2,10p' "$0"; exit 1
    ;;
esac
echo "Signing identity ready."
