#!/bin/sh
# Refresh contract/ from a couchloom-cast checkout: copies its protocol/fixtures and
# protocol/CONTRACT.md, records which contract they belong to in contract/STAMP, and writes
# contract/SHA256SUMS over every copied file. ContractCopyTests fails when the copy and the
# manifest disagree, or when a fixture claims another protocol number than the stamp.
#
#   sh tools/refresh-contract.sh ../couchloom-cast
set -eu
src=$(cd "${1:?usage: refresh-contract.sh PATH-TO-couchloom-cast}" && pwd)
here=$(cd "$(dirname "$0")/.." && pwd)
test -d "$src/protocol/fixtures" || { echo "$src has no protocol/fixtures" >&2; exit 2; }
protocol=$(sed -n 's/^PROTOCOL = \([0-9][0-9]*\)$/\1/p' "$src/protocol/src/couchloom_protocol/constants.py")
assist=$(sed -n 's/^ASSIST_PROTOCOL = \([0-9][0-9]*\)$/\1/p' "$src/protocol/src/couchloom_protocol/constants.py")
package=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$src/protocol/pyproject.toml" | head -n 1)
title=$(head -n 1 "$src/protocol/CONTRACT.md" | sed "s/^# *//")
commit=$(git -C "$src" rev-parse --verify -q HEAD 2>/dev/null || echo "none (uncommitted)")
test -n "$protocol" || { echo "no PROTOCOL in couchloom_protocol/constants.py" >&2; exit 2; }
rm -rf "$here/contract/fixtures"
mkdir -p "$here/contract"
cp -R "$src/protocol/fixtures" "$here/contract/fixtures"
cp "$src/protocol/CONTRACT.md" "$here/contract/CONTRACT.md"
find "$here/contract/fixtures" -name .DS_Store -delete
cat > "$here/contract/STAMP" <<STAMP
# Where contract/fixtures and contract/CONTRACT.md came from. Written by tools/refresh-contract.sh; do not edit.
source=Plasma-Bigscreen-Suite/couchloom-cast protocol/fixtures protocol/CONTRACT.md
commit=$commit
contract=$title
protocol=$protocol
assist-protocol=${assist:-none}
couchloom-protocol=$package
STAMP
if command -v sha256sum > /dev/null; then sum="sha256sum"; else sum="shasum -a 256"; fi
(cd "$here/contract" && { echo CONTRACT.md; find fixtures -type f | LC_ALL=C sort; } | xargs $sum > SHA256SUMS)
echo "contract/: protocol $protocol, assist $assist, couchloom-protocol $package, commit $commit"
