#!/usr/bin/env bash
set -uo pipefail

# Unit tests for scripts/validate-release-pr.sh.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/assert.sh
source "${TESTS_DIR}/assert.sh"

VALIDATE="${TESTS_DIR}/../scripts/validate-release-pr.sh"
MARKER='<!-- changelog:auto -->'
WRITTEN=$(printf '%s\n' '## Summary' '' 'Snaps faster.' '' "$MARKER" '' '- fix: x')
UNWRITTEN=$(printf '%s\n' '## Summary' '' '<!-- release-summary:todo -->' '' "$MARKER")

assert_status "valid semver release PR" 0 "$VALIDATE" semver "Release v8.0.0" "$WRITTEN" v7
assert_status "valid integer release PR" 0 "$VALIDATE" integer "Release v8" "$WRITTEN" v7
assert_status "skipped version" 1 "$VALIDATE" semver "Release v9.0.0" "$WRITTEN" v7
assert_status "malformed title" 1 "$VALIDATE" semver "Release 8.0.0" "$WRITTEN" v7
assert_status "unwritten summary" 1 "$VALIDATE" semver "Release v8.0.0" "$UNWRITTEN" v7
assert_status "missing marker" 1 "$VALIDATE" semver "Release v8.0.0" "no marker" v7
assert_status "pre-release" 0 "$VALIDATE" semver "Release v0.1.1-next.1" "$WRITTEN" v0.1.1-next.0 next v0.1.0
assert_status "skipped pre-release" 1 "$VALIDATE" semver "Release v0.1.1-next.2" "$WRITTEN" v0.1.1-next.0 next v0.1.0
assert_status "pre-release not enabled" 1 "$VALIDATE" semver "Release v0.1.1-next.0" "$WRITTEN" v0.1.0 "" v0.1.0
assert_status "usage" 2 "$VALIDATE" semver "Release v8.0.0"

output=$("$VALIDATE" semver "Release v9.0.0" "$UNWRITTEN" v7 2>&1)
assert_contains "reports the title" "$output" "Disallowed version transition"
assert_contains "reports the summary too" "$output" "no release summary"

# --- the workflow's gate ------------------------------------------------------

GATE="${TESTS_DIR}/../scripts/release-pr-gate.sh"
assert_eq "checks a ready release PR" "skip=false" "$("$GATE" "Release v8.0.0" false 2>/dev/null)"
assert_eq "skips a draft release PR" "skip=true" "$("$GATE" "Release v8.0.0" true 2>/dev/null)"
assert_eq "skips a PR that is not a release PR" "skip=true" "$("$GATE" "fix: x" false 2>/dev/null)"
assert_eq "skips a draft that is not a release PR" "skip=true" "$("$GATE" "fix: x" true 2>/dev/null)"
assert_status "gate usage" 2 "$GATE" "Release v8.0.0"

finish
