#!/bin/bash
# Downloads the Privatemode SDK (29 MB, therefore not in git) into Vendor/, pinned to an exact version and checksum.
# To update: change VERSION, and SHA512 to the output of `npm view privatemode-ai@<version> dist.integrity`.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=1.70.0
SHA512="ViH29XB48gh9AbfuDvVZtmoI/+OSpHiqR3na1JpmnSClizL/ewKfhf5DEzYWCEPxaYCloZdlF/VhgbHvHfhq/w=="
OUT=Vendor/privatemode

[ "$(cat $OUT/VERSION 2>/dev/null)" = "$VERSION $SHA512" ] && exit 0
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
echo "Downloading privatemode-ai $VERSION"
curl -fsSL --retry 3 -o "$TMP/sdk.tgz" "https://registry.npmjs.org/privatemode-ai/-/privatemode-ai-$VERSION.tgz"
if [ "$(openssl dgst -sha512 -binary "$TMP/sdk.tgz" | base64 | tr -d '\n')" != "$SHA512" ]; then
  echo "error: privatemode-ai $VERSION does not match the pinned checksum" >&2; exit 1
fi
tar -xzf "$TMP/sdk.tgz" -C "$TMP"
rm -rf $OUT; mkdir -p $OUT
# Only the core client; the OpenAI wrapper would need the separate openai package.
for f in privatemode-ai.js wasm.js wasm_exec.js errors.js privatemode.wasm; do cp "$TMP/package/dist/$f" $OUT/; done
cp ThirdParty/privatemode-ai-LICENSE.txt $OUT/LICENSE.txt
echo "$VERSION $SHA512" > $OUT/VERSION
