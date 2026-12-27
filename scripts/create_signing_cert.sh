#!/usr/bin/env bash
# Creates/opens a dedicated local keychain with a self-signed "Code Signing" certificate so
# local builds get a STABLE code-signing identity.
#
# Why: macOS TCC (Microphone, Accessibility, Screen Recording, Camera) pins an ad-hoc signed
# app's grant to its per-build cdhash. Every rebuild changes the cdhash, so System Settings can
# still show a toggle as on while macOS treats the rebuilt app as a stranger (and Glidepath's
# Permissions tab shows "Not granted"). Signing with a certificate makes the designated
# requirement:
#   identifier "com.glidepath.app" and certificate leaf = H"<cert hash>"
# which stays the same across every rebuild, so grants survive.
#
# The identity lives in a dedicated keychain (~/Library/Keychains/glidepath-signing.keychain-db),
# NOT the login keychain, so it works from headless SSH sessions where the login keychain is
# locked. Its random password is stored beside it with 0600 permissions. Idempotent, no sudo,
# no Apple Developer account. Self-signed builds are for local use (not notarized for public
# distribution).
set -euo pipefail

CERT_NAME="${GLIDEPATH_SIGN_IDENTITY:-Glidepath Local Code Signing}"
KEYCHAIN="${GLIDEPATH_KEYCHAIN:-$HOME/Library/Keychains/glidepath-signing.keychain-db}"
PW_FILE="${GLIDEPATH_KEYCHAIN_PASSWORD_FILE:-$HOME/Library/Application Support/Glidepath/signing-keychain-password}"

if [[ -f "$KEYCHAIN" && -f "$PW_FILE" ]] && security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -qF "$CERT_NAME"; then
  security unlock-keychain -p "$(cat "$PW_FILE")" "$KEYCHAIN" >/dev/null 2>&1 || true
  echo "Code-signing identity already present: $CERT_NAME ($KEYCHAIN)"
  exit 0
fi

echo "Creating local code-signing identity '$CERT_NAME' in $KEYCHAIN"
mkdir -p "$(dirname "$PW_FILE")" "$(dirname "$KEYCHAIN")"
chmod 700 "$(dirname "$PW_FILE")"

if [[ ! -f "$PW_FILE" ]]; then
  (umask 077; openssl rand -hex 24 > "$PW_FILE")
fi
chmod 600 "$PW_FILE"
KEYCHAIN_PW="$(cat "$PW_FILE")"
if [[ ! -f "$KEYCHAIN" ]]; then
  security create-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"
fi
security unlock-keychain -p "$KEYCHAIN_PW" "$KEYCHAIN"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CERT_NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
  -days 3650 -config "$TMP/openssl.cnf" 2>/dev/null

# A non-empty password is required because `security import` rejects empty-password PKCS#12
# files. Prefer -legacy for older Security framework, fall back to default output when the
# system openssl (LibreSSL) does not support -legacy.
P12_PW="$(openssl rand -hex 16)"
if ! openssl pkcs12 -export -legacy \
  -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$CERT_NAME" -out "$TMP/cert.p12" -passout pass:"$P12_PW" 2>/dev/null; then
  openssl pkcs12 -export \
    -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$CERT_NAME" -out "$TMP/cert.p12" -passout pass:"$P12_PW" 2>/dev/null
fi

security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$P12_PW" -A -T /usr/bin/codesign >/dev/null
# Allow codesign to use the private key without a GUI keychain-access prompt.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PW" "$KEYCHAIN" >/dev/null 2>&1 || true

if ! security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -qF "$CERT_NAME"; then
  echo "error: failed to create code-signing identity $CERT_NAME" >&2
  exit 1
fi
echo "Created self-signed code-signing identity: $CERT_NAME"
security find-identity -p codesigning "$KEYCHAIN" | grep -F "$CERT_NAME" || true
