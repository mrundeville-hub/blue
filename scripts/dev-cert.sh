#!/bin/sh
# One-time: a self-signed code-signing identity "samesame Development" in the login keychain.
# Dev builds signed with it keep the same signature across rebuilds, so macOS remembers
# "Always Allow" for keychain items (WebKit's WebCrypto key) and privacy prompts.
# Remove later with: security delete-identity -c "samesame Development"
set -e
NAME="samesame Development"
if security find-identity -p codesigning | grep -q "$NAME"; then echo "exists"; exit 0; fi
TMP=$(mktemp -d)
cat > "$TMP/cert.cnf" <<CNF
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
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" -passout pass:samesame -out "$TMP/id.p12" 2>/dev/null
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P samesame -T /usr/bin/codesign >/dev/null
rm -rf "$TMP"
echo "created"
