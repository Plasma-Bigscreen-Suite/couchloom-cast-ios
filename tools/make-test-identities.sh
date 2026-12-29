#!/bin/sh
# Writes the two TLS identities the tests' loopback server uses, shaped like the certificate a
# Couchloom Cast receiver makes for itself (P-256, self-signed, name couchloom-cast.local, not a
# CA, ten years). They identify nothing: the keys are public test data, never a TV's.
#
#   sh tools/make-test-identities.sh          (needs OpenSSL 3)
set -eu
out=$(cd "$(dirname "$0")/.." && pwd)/Tests/CouchloomTestSupport/Resources/identities
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
for name in tv-a tv-b; do
  openssl ecparam -name prime256v1 -genkey -noout -out "$work/$name.key"
  openssl req -new -x509 -key "$work/$name.key" -sha256 -days 3650 \
    -subj "/CN=Couchloom Cast test $name" \
    -addext "subjectAltName=DNS:couchloom-cast.local" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -out "$work/$name.pem"
  openssl x509 -in "$work/$name.pem" -outform DER -out "$out/$name.der"
  # 3DES and SHA-1 are what every version of Apple's PKCS #12 reader takes.
  openssl pkcs12 -export -inkey "$work/$name.key" -in "$work/$name.pem" -name "$name" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -passout pass:couchloom-test -out "$out/$name.p12"
  # The pin as the receiver computes it, for the tests to compare with their own computation.
  openssl x509 -in "$work/$name.pem" -pubkey -noout | openssl pkey -pubin -outform DER \
    | openssl dgst -sha256 -binary | openssl base64 -A | tr '+/' '-_' | tr -d '=' > "$out/$name.pin"
done
ls -l "$out"
