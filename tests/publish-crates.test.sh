#!/usr/bin/env bash
set -uo pipefail

# Tests for scripts/publish-crates.sh with a fake `cargo` that answers
# `metadata` from a file and records what is published, and a fake `curl` that
# answers from an index on disk.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/assert.sh
source "${TESTS_DIR}/assert.sh"

SCRIPT="${TESTS_DIR}/../scripts/publish-crates.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "${WORK}/bin" "${WORK}/repo"
cat >"${WORK}/bin/cargo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s|%s\n' "$PWD" "$(ls -A)" >>"${WORK}/directories"
case "$1" in
  metadata)
    [[ "$*" == *"--manifest-path ${WORK}/repo/Cargo.toml"* ]]
    cat "${WORK}/metadata"
    ;;
  publish) printf '%s\n' "$*" >>"${WORK}/published" ;;
esac
EOF
cat >"${WORK}/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) output="$2"; shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
printf '%s\n' "$url" >>"${WORK}/requests"
if [ -e "${WORK}/index-status" ]; then
  # Leave the answer empty, so that only the status or the exit code of curl
  # tells the script that the request failed.
  : >"$output"
  cat "${WORK}/index-status"
  exit "$(cat "${WORK}/index-exit")"
fi
entries="${WORK}/index/${url#https://index.crates.io/}"
if [ -e "$entries" ]; then
  cp "$entries" "$output"
  printf 200
else
  : >"$output"
  printf 404
fi
EOF
chmod +x "${WORK}/bin/cargo" "${WORK}/bin/curl"
export WORK PATH="${WORK}/bin:${PATH}"

# workspace <name>:<version>:<publish as JSON>...
workspace() {
  local member name version publish
  for member in "$@"; do
    IFS=: read -r name version publish <<<"$member"
    printf '{"name":"%s","version":"%s","publish":%s}\n' "$name" "$version" "$publish"
  done | jq -s '{packages: .}' >"${WORK}/metadata"
}

# index <path> <line>...
index() {
  mkdir -p "$(dirname "${WORK}/index/$1")"
  printf '%s\n' "${@:2}" >"${WORK}/index/$1"
}

# publish <version>, from inside the repository
publish() {
  : >"${WORK}/published"
  : >"${WORK}/directories"
  : >"${WORK}/requests"
  (cd "${WORK}/repo" && CARGO_REGISTRY_TOKEN=secret VERSION="$1" bash "$SCRIPT" .) >"${WORK}/out" 2>&1
}

PUBLISH="publish --no-verify --registry crates-io --manifest-path ${WORK}/repo/Cargo.toml"

index de/mo/demo-core '{"vers":"1.2.2","yanked":false}'
index de/mo/demo-cli '{"vers":"1.2.2","yanked":false}'
workspace demo-cli:1.2.3:null 'demo-core:1.2.3:["other","crates-io"]' \
  'fixture:0.0.0:[]' 'internal:1.2.3:["other"]'

publish 1.2.3
assert_eq "publishes" "0" "$?"
assert_eq "publishes every publishable crate in one call" \
  "${PUBLISH} -p demo-cli -p demo-core" "$(cat "${WORK}/published")"
assert_eq "runs cargo twice" "2" "$(grep -c '' "${WORK}/directories")"
assert_not_contains "runs cargo outside the checkout" "$(cat "${WORK}/directories")" "${WORK}/repo"
assert_eq "runs cargo in an empty directory" "" "$(cut -d'|' -f2 "${WORK}/directories" | tr -d '\n')"
assert_not_contains "does not print the token" "$(cat "${WORK}/out")" "secret"

index de/mo/demo-core '{"vers":"1.2.2","yanked":false}' '{"vers":"1.2.3","yanked":true}'
publish 1.2.3
assert_eq "re-running succeeds" "0" "$?"
assert_eq "skips what is published, even if yanked" "${PUBLISH} -p demo-cli" "$(cat "${WORK}/published")"

index de/mo/demo-cli '{"vers":"1.2.2","yanked":false}' '{"vers":"1.2.3","yanked":false}'
publish 1.2.3
assert_eq "succeeds when everything is published" "0" "$?"
assert_eq "does not call cargo publish then" "" "$(cat "${WORK}/published")"

# From here on, demo-core comes first and is fit to publish, so a script that
# published before checking every crate would be caught.
index de/mo/demo-core '{"vers":"1.2.2","yanked":false}'
index de/mo/demo-cli '{"vers":"1.2.2","yanked":false}'

workspace demo-core:1.2.3:null demo-cli:1.2.2:null
publish 1.2.3
assert_eq "refuses a crate at another version" "1" "$?"
assert_eq "checks every version before publishing" "" "$(cat "${WORK}/published")"
assert_contains "names the crate at another version" "$(cat "${WORK}/out")" "demo-cli is at 1.2.2"

workspace demo-core:1.2.3:null brand-new:1.2.3:null
publish 1.2.3
assert_eq "refuses a crate that was never published" "1" "$?"
assert_eq "checks every crate before publishing" "" "$(cat "${WORK}/published")"
assert_contains "says how to publish a new crate" "$(cat "${WORK}/out")" \
  "Publish its first version by hand and configure its Trusted Publisher"

workspace demo-core:1.2.3:null
printf 503 >"${WORK}/index-status"
printf 0 >"${WORK}/index-exit"
publish 1.2.3
assert_eq "stops when the index answers with an error" "1" "$?"
assert_eq "publishes nothing then" "" "$(cat "${WORK}/published")"
# curl reports the status 200 even when the answer was cut off.
printf 200 >"${WORK}/index-status"
printf 18 >"${WORK}/index-exit"
publish 1.2.3
assert_eq "stops when the answer was cut off" "1" "$?"
assert_eq "publishes nothing after a cut off answer" "" "$(cat "${WORK}/published")"
rm "${WORK}/index-status"
index de/mo/demo-core '<html>'
publish 1.2.3
assert_eq "stops when the answer is not an index" "1" "$?"
assert_eq "publishes nothing on such an answer" "" "$(cat "${WORK}/published")"

workspace 'fixture:1.2.3:[]'
publish 1.2.3
assert_eq "refuses a workspace without a publishable crate" "1" "$?"
assert_contains "says that there is no crate" "$(cat "${WORK}/out")" "No crate to publish"
assert_eq "does not call cargo publish without a crate" "" "$(cat "${WORK}/published")"

workspace a:1.2.3:null ab:1.2.3:null Abc:1.2.3:null Abcd:1.2.3:null abcde:1.2.3:null
for path in 1/a 2/ab 3/a/abc ab/cd/abcd ab/cd/abcde; do
  index "$path" '{"vers":"1.2.3","yanked":false}'
done
publish 1.2.3
assert_eq "finds names of every length" "0" "$?"
assert_eq "asks the index at the right paths" \
  "$(printf 'https://index.crates.io/%s\n' 1/a 2/ab 3/a/abc ab/cd/abcd ab/cd/abcde)" \
  "$(cat "${WORK}/requests")"

finish
