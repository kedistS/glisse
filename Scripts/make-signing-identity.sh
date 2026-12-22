#!/bin/bash
# Optional, one-time setup for signing local releases across rebuilds.
# Adds one self-signed, non-CA certificate and non-exportable private key
# to the login keychain. Only codesign is added to this key’s access list.
# No trust, privacy, or other key settings are changed. macOS may ask you
# to approve this key’s first use. Run with --remove to delete this identity.

set -euo pipefail
umask 077
export PATH=/usr/bin:/bin
cd "$(dirname "$0")/.."

NAME="Glisse Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

# ---------------------------------------------------------------- removal

if [ "${1:-}" = "--remove" ]; then
  echo "--> removing '$NAME'"
  security delete-identity -c "$NAME" "$KEYCHAIN" 2>/dev/null || true
  security delete-certificate -c "$NAME" "$KEYCHAIN" 2>/dev/null || true
  if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "    still present; remove it by hand in Keychain Access." >&2
    exit 1
  fi
  echo "    removed. Future builds fall back to ad-hoc signing."
  exit 0
fi

# ---------------------------------------------------------------- already there

if security find-identity -p codesigning "$KEYCHAIN" | grep -Fq "\"$NAME\""; then
  echo "Identity already present:"
  security find-identity -p codesigning | grep "$NAME"
  echo ""
  echo "Run 'make release' and it will be used automatically."
  exit 0
fi

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "A Glisse certificate already exists without a usable identity. Check Keychain Access." >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------- certificate

echo "--> generating a key and a self-signed code-signing certificate"

cat > "$WORK/openssl.cnf" <<'CNF'
[ req ]
distinguished_name = dn
x509_extensions    = ext
prompt             = no

[ dn ]
CN = Glisse Local Signing

[ ext ]
basicConstraints       = critical,CA:false
keyUsage               = critical,digitalSignature
extendedKeyUsage       = critical,codeSigning
subjectKeyIdentifier   = hash
CNF

# Keep the private key encrypted even inside the private temporary directory.
export P12_PASSWORD="$(openssl rand -hex 32)"
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
  -passout env:P12_PASSWORD -config "$WORK/openssl.cnf" 2>/dev/null

# Use the system LibreSSL PKCS#12 format supported by the macOS keychain.
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/identity.p12" -passin env:P12_PASSWORD -passout env:P12_PASSWORD \
  -name "$NAME"

echo "--> importing into the login keychain"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -x \
  -P "$P12_PASSWORD" -T /usr/bin/codesign >/dev/null
unset P12_PASSWORD

if security find-identity -p codesigning "$KEYCHAIN" | grep -Fq "\"$NAME\""; then
  echo "Created $NAME. Run make release and approve the new build in System Settings for PiP."
else
  echo "Check that $NAME is available in Keychain Access before rebuilding." >&2
  exit 1
fi
