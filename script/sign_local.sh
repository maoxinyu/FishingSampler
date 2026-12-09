#!/bin/bash
# Sign only this local app. Keep its key separate from the login keychain.
set -euo pipefail
umask 077
app=${1:?app bundle required}
storage="$HOME/Library/Application Support/FishingSampler/Signing"
mkdir -p "$storage"
chain="$storage/FishingSampler.keychain-db"
if [[ ! -e "$chain" ]]; then
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  openssl rand -hex 32 > "$storage/keychain.pass"
  password=$(cat "$storage/keychain.pass")
  openssl req -new -newkey rsa:3072 -x509 -nodes -days 3650 \
    -subj "/CN=FishingSampler Local Development/" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=codeSigning" \
    -keyout "$scratch/key" -out "$scratch/cert" 2>/dev/null
  openssl pkcs12 -export -legacy -inkey "$scratch/key" -in "$scratch/cert" \
    -out "$scratch/id.p12" -passout "file:$storage/keychain.pass"
  openssl x509 -in "$scratch/cert" -fingerprint -sha1 -noout | cut -d= -f2 | tr -d ':' > "$storage/fingerprint"
  security create-keychain -p "$password" "$chain"
  security unlock-keychain -p "$password" "$chain"
  security import "$scratch/id.p12" -k "$chain" -P "$password" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$chain" >/dev/null
fi
security unlock-keychain -p "$(cat "$storage/keychain.pass")" "$chain"
trap 'security lock-keychain "$chain"; if [[ -n "${scratch:-}" ]]; then rm -rf "$scratch"; fi' EXIT
fingerprint=$(cat "$storage/fingerprint")
codesign --force --keychain "$chain" --sign "$fingerprint" --timestamp=none \
  -r "=designated => identifier \"local.forever.FishingSampler\" and certificate leaf = H\"$fingerprint\"" "$app"
codesign --verify --strict "$app"
