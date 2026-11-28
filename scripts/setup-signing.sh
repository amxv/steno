#!/bin/bash
set -euo pipefail
umask 077
source "$(dirname "$0")/signing-common.sh"
lock_signing

# Never import into an existing unrelated keychain, even via an environment override.
[[ "$keychain" == "$HOME/Library/Keychains/steno-signing.keychain-db" && ! -L "$keychain" ]] || {
    echo "Setup requires the dedicated steno-signing.keychain-db path" >&2
    exit 1
}
if [[ -e "$keychain" ]]; then
    security unlock-keychain -p "" "$keychain"
    sha=$(fingerprint)
    [[ -n "$sha" ]] || { echo "Existing steno keychain has no usable identity. Preserve it for recovery." >&2; exit 1; }
    echo "$identity already exists: $sha"
    exit 0
fi

temporary=$(mktemp -d)
trap '/bin/rm -R "$temporary"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$temporary/openssl.cnf" <<EOF
[req]
distinguished_name = subject
prompt = no
x509_extensions = codesign
[subject]
CN = $identity
[codesign]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
EOF
openssl req -new -newkey rsa:3072 -x509 -sha256 -days 3650 -nodes \
    -config "$temporary/openssl.cnf" -keyout "$temporary/key.pem" -out "$temporary/cert.pem" >/dev/null 2>&1
password=$(openssl rand -hex 24)
openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -passout "pass:$password" -inkey "$temporary/key.pem" -in "$temporary/cert.pem" -out "$temporary/identity.p12"
security create-keychain -p "" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "" "$keychain"
security import "$temporary/identity.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$keychain" >/dev/null
sha=$(fingerprint)
[[ -n "$sha" ]]
echo "Created $identity: $sha"
