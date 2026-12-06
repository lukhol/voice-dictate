#!/bin/bash
# Creates a self-signed code signing certificate "VoiceDictate Local" in the login keychain, once per Mac.
# macOS binds the Accessibility permission to the app's signature; with a stable certificate
# the permission survives rebuilds. Not needed for anything else.
set -euo pipefail

NAME="VoiceDictate Local"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "\"$NAME\" already exists"
  exit 0
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -days 3650 -config "$WORK/cert.cnf" 2>/dev/null
PASSWORD=$(openssl rand -hex 12)
# -legacy: macOS `security` can't read the PKCS#12 encryption that OpenSSL 3 uses by default.
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/id.p12" -passout "pass:$PASSWORD" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/id.p12" -passout "pass:$PASSWORD"
security import "$WORK/id.p12" -k ~/Library/Keychains/login.keychain-db -P "$PASSWORD" -T /usr/bin/codesign
echo "Created \"$NAME\""
