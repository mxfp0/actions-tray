#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

: "${GITHUB_REPOSITORY:?Missing repository}"
: "${GITHUB_REF_NAME:?Missing release tag}"
: "${SPARKLE_PRIVATE_ED_KEY:?Set the SPARKLE_PRIVATE_ED_KEY secret to sign Sparkle updates}"

TOOLS=.build/artifacts/sparkle/Sparkle/bin
RELEASE=build/release
ARCHIVE="$RELEASE/ActionsTray-${GITHUB_REF_NAME}.zip"
FEED="$RELEASE/appcast.xml"
BASE_URL="https://github.com/$GITHUB_REPOSITORY/releases"
DOWNLOAD_URL="$BASE_URL/download/$GITHUB_REF_NAME/"

printf '%s\n' "$SPARKLE_PRIVATE_ED_KEY" | "$TOOLS/generate_appcast" --ed-key-file - \
    --maximum-deltas 0 --download-url-prefix "$DOWNLOAD_URL" \
    --link "$BASE_URL/tag/$GITHUB_REF_NAME" "$RELEASE"

SIGNATURE=$(xmllint --nonet --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$FEED")
if [[ -z "$SIGNATURE" ]]; then
    echo "Missing archive signature. Check that the Sparkle public and private keys match." >&2
    exit 1
fi

printf '%s\n' "$SPARKLE_PRIVATE_ED_KEY" | "$TOOLS/sign_update" --verify --ed-key-file - "$ARCHIVE" "$SIGNATURE"
printf '%s\n' "$SPARKLE_PRIVATE_ED_KEY" | "$TOOLS/sign_update" --verify --ed-key-file - "$FEED"
