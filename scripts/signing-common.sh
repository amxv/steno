# Sourced by the macOS signing scripts.
identity="steno Local Development"
keychain="${STENO_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/steno-signing.keychain-db}"

fingerprint() {
    # Self-signed development identities are absent from the valid-only (-v) list.
    security find-identity -p codesigning "$keychain" |
        awk -v name="\"$identity\"" '
            /Valid identities only/ { exit }
            index($0, name) && length($2) == 40 { print $2; exit }
        '
}

lock_signing() {
    exec 9>"$(getconf DARWIN_USER_TEMP_DIR)com.amxv.steno.signing.lock"
    /usr/bin/lockf 9
}
