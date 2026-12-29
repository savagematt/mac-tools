#!/bin/sh
# Signs an app with a certificate kept in your login keychain, made the first
# time. macOS then sees each build as the same app, so permissions such as Full
# Disk Access survive a reinstall. Signed ad hoc, every build is a new app.
#
# Usage: sign.sh <app>. If anything fails the app keeps its ad hoc signature.
name="MacTools Local Signing"
app="$1"
keychain="$HOME/Library/Keychains/login.keychain-db"

identity() {
  security find-identity -p codesigning "$keychain" 2>/dev/null | awk -v n="\"$name\"" 'index($0, n) { print $2; exit }'
}

make_identity() (
  umask 077
  dir=$(mktemp -d) || exit 1
  trap 'rm -rf "$dir"' EXIT
  cat > "$dir/conf" <<CONF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$name
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CONF
  pass=$(/usr/bin/openssl rand -hex 16) &&
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$dir/key" -out "$dir/cert" -days 7300 -config "$dir/conf" 2>/dev/null &&
  /usr/bin/openssl pkcs12 -export -inkey "$dir/key" -in "$dir/cert" -out "$dir/identity.p12" -name "$name" -passout "pass:$pass" &&
  # Not extractable, and no program may use it without asking you.
  security import "$dir/identity.p12" -f pkcs12 -k "$keychain" -P "$pass" -x
)

id=$(identity)
if [ -z "$id" ]; then
  echo "Making a signing certificate in your login keychain, called $name"
  make_identity || echo "Making it failed" >&2
  id=$(identity)
  [ -n "$id" ] || { echo "It isn't in the keychain, which has:"; security find-identity -p codesigning "$keychain"; } >&2
fi
if [ -n "$id" ]; then
  echo "macOS may ask for your login password so that codesign can use the key"
  # Signed as a copy, so that a failure leaves the app as it was.
  copy="$app.signing"
  rm -rf "$copy"
  if cp -R "$app" "$copy" && codesign --force --sign "$id" "$copy" && codesign --verify --strict "$copy" &&
     codesign -d -r- "$copy" 2>/dev/null | grep -q 'certificate'; then
    rm -rf "$app" && mv "$copy" "$app"
    echo "Signed with $name"
    exit 0
  fi
  rm -rf "$copy"
fi
echo "Couldn't sign with a certificate, so macOS will want permissions granted again" >&2
exit 1
