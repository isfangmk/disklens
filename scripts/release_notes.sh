#!/bin/bash
# Prints the CHANGELOG.md section for a version (for example `1.0.0`) so it
# can be used as GitHub Release notes. Exits non-zero when the section is
# missing or empty.
#
#   ./scripts/release_notes.sh            # version from the VERSION file
#   ./scripts/release_notes.sh 1.0.0
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"

if ! output="$(awk -v header="## [${VERSION}]" '
    index($0, header) == 1 { printing = 1; found = 1; next }
    printing && (index($0, "## [") == 1 || substr($0, 1, 1) == "[") { exit }
    printing && !started { if ($0 ~ /^[[:space:]]*$/) next; started = 1 }
    printing { print }
    END { if (!found) exit 1 }
' "$ROOT/CHANGELOG.md")"; then
    echo "error: CHANGELOG.md has no '## [${VERSION}]' section" >&2
    exit 1
fi

if [ -z "${output//[[:space:]]/}" ]; then
    echo "error: CHANGELOG.md section '## [${VERSION}]' is empty" >&2
    exit 1
fi
printf '%s\n' "$output"
