#!/bin/sh
# Generates CouchloomCast.xcodeproj from project.yml with XcodeGen. The version CI uses is pinned
# in .github/workflows/ci.yml; `brew install xcodegen` gives a developer the same tool.
set -eu
cd "$(dirname "$0")/.."
command -v xcodegen > /dev/null || { echo "xcodegen is not installed (brew install xcodegen)" >&2; exit 2; }
xcodegen generate --spec project.yml
