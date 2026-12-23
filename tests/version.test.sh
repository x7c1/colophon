#!/usr/bin/env bash
set -uo pipefail

# Unit tests for scripts/lib/version.sh.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/assert.sh
source "${TESTS_DIR}/assert.sh"
# shellcheck source=scripts/lib/version.sh
source "${TESTS_DIR}/../scripts/lib/version.sh"

# --- release_title / version_from_title -------------------------------------

assert_eq "release_title" "Release v8.0.0" "$(release_title 8.0.0)"
assert_eq "semver title" "8.0.1" "$(version_from_title semver 'Release v8.0.1')"
assert_eq "integer title" "8" "$(version_from_title integer 'Release v8')"
assert_status "semver rejects an integer title" 1 version_from_title semver "Release v8"
assert_status "integer rejects a semver title" 1 version_from_title integer "Release v8.0.0"
assert_status "semver rejects a suffix" 1 version_from_title semver "Release v8.0.0-rc1"
assert_status "semver rejects a missing v" 1 version_from_title semver "Release 8.0.0"
assert_status "unknown scheme" 1 version_from_title calver "Release v2026.10"

# --- default_next_version ---------------------------------------------------

assert_eq "semver without a tag starts at 0.1.0" "0.1.0" "$(default_next_version semver '')"
assert_eq "semver bumps the patch" "0.3.11" "$(default_next_version semver v0.3.10)"
assert_eq "semver reads a legacy integer tag as N.0.0" "7.0.1" "$(default_next_version semver v7)"
assert_eq "integer without a tag starts at 1" "1" "$(default_next_version integer '')"
assert_eq "integer adds one" "8" "$(default_next_version integer v7)"
assert_status "integer rejects a semver tag" 1 default_next_version integer v1.0.0
assert_status "semver rejects a malformed tag" 1 default_next_version semver release-1

# --- check_transition: semver -----------------------------------------------

assert_status "semver patch+1" 0 check_transition semver v0.3.10 0.3.11
assert_status "semver minor+1" 0 check_transition semver v0.3.10 0.4.0
assert_status "semver major+1" 0 check_transition semver v0.3.10 1.0.0
assert_status "semver first release from v0.0.0" 0 check_transition semver "" 0.1.0
assert_status "semver legacy v7 -> 8.0.0" 0 check_transition semver v7 8.0.0
assert_status "semver legacy v7 -> 7.0.1" 0 check_transition semver v7 7.0.1
assert_status "semver same version" 1 check_transition semver v0.3.10 0.3.10
assert_status "semver skipped patch" 1 check_transition semver v0.3.10 0.3.12
assert_status "semver minor without patch reset" 1 check_transition semver v0.3.10 0.4.1
assert_status "semver major without minor reset" 1 check_transition semver v0.3.10 1.3.0
assert_status "semver downgrade" 1 check_transition semver v0.3.10 0.2.0
assert_status "semver legacy v7 -> 9.0.0" 1 check_transition semver v7 9.0.0
assert_status "semver malformed version" 1 check_transition semver v0.3.10 0.4

# --- check_transition: integer ----------------------------------------------

assert_status "integer +1" 0 check_transition integer v7 8
assert_status "integer first release" 0 check_transition integer "" 1
assert_status "integer skip" 1 check_transition integer v7 9
assert_status "integer same" 1 check_transition integer v7 7
assert_status "integer semver version" 1 check_transition integer v7 8.0.0
assert_status "integer semver tag" 1 check_transition integer v7.0.0 8

# --- pre-releases -----------------------------------------------------------

assert_eq "title with a pre-release" "0.1.0-next.2" "$(version_from_title semver 'Release v0.1.0-next.2' next)"
assert_eq "a stable title still reads" "0.1.0" "$(version_from_title semver 'Release v0.1.0' next)"
assert_status "title with another identifier" 1 version_from_title semver "Release v0.1.0-beta.2" next
assert_status "title without a number" 1 version_from_title semver "Release v0.1.0-next" next
assert_status "title with a leading zero" 1 version_from_title semver "Release v0.1.0-next.01" next
assert_status "integer takes no identifier" 1 version_from_title integer "Release v8" next
assert_status "identifier with a regex character" 1 version_from_title semver "Release v0.1.0" "n.*"

assert_eq "a pre-release counts up" "0.1.0-next.2" "$(default_next_version semver v0.1.0-next.1 next)"
assert_eq "a pre-release counts past 9" "0.1.0-next.10" "$(default_next_version semver v0.1.0-next.9 next)"
assert_eq "a stable release bumps the patch" "0.1.1" "$(default_next_version semver v0.1.0 next)"
assert_eq "no tag starts at 0.1.0" "0.1.0" "$(default_next_version semver '' next)"
assert_status "a pre-release tag needs the identifier" 1 default_next_version semver v0.1.0-next.1

# <name> <status> <last_tag> <last_stable> <version>
transition() {
  assert_status "$1" "$2" check_transition semver "$3" "$5" next "$4"
}
transition "first pre-release" 0 "" "" 0.1.0-next.0
transition "first pre-release starts at 0" 1 "" "" 0.1.0-next.1
transition "next pre-release before any stable" 0 v0.1.0-next.1 "" 0.1.0-next.2
transition "settle before any stable" 0 v0.1.0-next.1 "" 0.1.0
transition "stable to patch" 0 v0.1.0 v0.1.0 0.1.1
transition "stable to patch pre-release" 0 v0.1.0 v0.1.0 0.1.1-next.0
transition "stable to minor pre-release" 0 v0.1.0 v0.1.0 0.2.0-next.0
transition "stable to major pre-release" 0 v0.1.0 v0.1.0 1.0.0-next.0
transition "stable to its own pre-release" 1 v0.1.0 v0.1.0 0.1.0-next.0
transition "stable to a skipped patch pre-release" 1 v0.1.0 v0.1.0 0.1.2-next.0
transition "settle a pre-release" 0 v0.1.1-next.3 v0.1.0 0.1.1
transition "next pre-release" 0 v0.1.1-next.3 v0.1.0 0.1.1-next.4
transition "same pre-release" 1 v0.1.1-next.3 v0.1.0 0.1.1-next.3
transition "skipped pre-release" 1 v0.1.1-next.3 v0.1.0 0.1.1-next.5
transition "pre-release to minor pre-release" 0 v0.1.1-next.3 v0.1.0 0.2.0-next.0
transition "minor pre-release starts at 0" 1 v0.1.1-next.3 v0.1.0 0.2.0-next.4
transition "pre-release to stable minor" 0 v0.1.1-next.3 v0.1.0 0.2.0
transition "pre-release past an unreleased patch" 1 v0.1.1-next.3 v0.1.0 0.1.2-next.0
transition "back below a pre-release" 1 v0.2.0-next.0 v0.1.0 0.1.1
transition "integer version" 1 v0.1.0 v0.1.0 1
assert_status "pre-release without the identifier" 1 check_transition semver v0.1.0 0.1.1-next.0

finish
