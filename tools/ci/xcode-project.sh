#!/bin/bash
# Installs the pinned XcodeGen on a runner and generates the Xcode project with it. XCODEGEN_VERSION
# and XCODEGEN_SHA256 come from .github/workflows/apple.yml.
set -euo pipefail
zip="$RUNNER_TEMP/xcodegen.zip"
curl --fail --silent --show-error --location --output "$zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
echo "$XCODEGEN_SHA256  $zip" | shasum -a 256 --check
unzip -q "$zip" -d "$RUNNER_TEMP"
PATH="$RUNNER_TEMP/xcodegen/bin:$PATH" sh "$(dirname "$0")/../generate-project.sh"
