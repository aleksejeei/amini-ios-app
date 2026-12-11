#!/usr/bin/env bash
set -euo pipefail

CONFIGURATION="${CONFIGURATION:-Release}"
ARCHIVE_PATH="${ARCHIVE_PATH:-build/Amini.xcarchive}"
EXPORT_PATH="${EXPORT_PATH:-build/export}"
API_BASE_URL="${API_BASE_URL:-}"

./scripts/generate-project.sh

EXTRA_ARGS=()
if [[ -n "$API_BASE_URL" ]]; then
  EXTRA_ARGS+=("AMINI_API_BASE_URL=$API_BASE_URL")
fi

xcodebuild archive \
  -project Amini.xcodeproj \
  -scheme Amini \
  -configuration "$CONFIGURATION" \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  CODE_SIGNING_ALLOWED=NO \
  ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}

rm -rf build/unsigned-ipa
mkdir -p build/unsigned-ipa/Payload
cp -R "$ARCHIVE_PATH/Products/Applications/Amini.app" build/unsigned-ipa/Payload/
(cd build/unsigned-ipa && zip -qry ../Amini-unsigned.ipa Payload)
echo "Unsigned IPA: build/Amini-unsigned.ipa"
