#!/bin/bash
# One-time setup: a self-signed certificate that signs every local build of the
# app the same way, so macOS remembers privacy permissions (audio recording)
# across rebuilds. Everything lives in ./signing (git-ignored); your login
# keychain is not touched. Safe to re-run: it does nothing if already set up.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR="signing"
KEYCHAIN="$PWD/$DIR/translator-dev.keychain-db"
NAME="Translator Local Signing"

if [ -f "$KEYCHAIN" ]; then
  echo "Signing is already set up ($KEYCHAIN)."
  exit 0
fi
mkdir -p "$DIR"
chmod 700 "$DIR"

PASS=$(openssl rand -hex 24)
printf '%s' "$PASS" > "$DIR/keychain-password"
chmod 600 "$DIR/keychain-password"

cat > "$DIR/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$DIR/key.pem" -out "$DIR/cert.pem" -config "$DIR/cert.cnf" 2>/dev/null
openssl pkcs12 -export -inkey "$DIR/key.pem" -in "$DIR/cert.pem" \
  -name "$NAME" -out "$DIR/identity.p12" -passout pass:"$PASS" 2>/dev/null

security create-keychain -p "$PASS" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"          # no auto-lock timeout
security unlock-keychain -p "$PASS" "$KEYCHAIN"
security import "$DIR/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KEYCHAIN" >/dev/null
rm -f "$DIR/identity.p12" "$DIR/key.pem"

echo "Created \"$NAME\" in $KEYCHAIN"
