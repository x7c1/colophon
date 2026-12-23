#!/usr/bin/env bash
set -uo pipefail

# Tests for scripts/publish-npm.sh with a fake `npm` that answers `view` from
# files and records what is published.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/assert.sh
source "${TESTS_DIR}/assert.sh"

SCRIPT="${TESTS_DIR}/../scripts/publish-npm.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "${WORK}/bin"
cat >"${WORK}/bin/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  view)
    case "$(cat "${WORK}/registry")" in
      down) echo "npm error code E500" >&2; exit 1 ;;
      *"$2"*) echo "found" ;;
      other-versions) ;;
      *) echo "npm error code E404" >&2; exit 1 ;;
    esac
    ;;
  publish)
    shift
    printf '%s\n' "$*" >>"${WORK}/published"
    cp "$NPM_CONFIG_USERCONFIG" "${WORK}/npmrc"
    ;;
esac
EOF
chmod +x "${WORK}/bin/npm"
export WORK PATH="${WORK}/bin:${PATH}"

# pack <file> <name> <version>
pack() {
  rm -rf "${WORK}/package"
  mkdir "${WORK}/package"
  printf '{"name":"%s","version":"%s"}\n' "$2" "$3" >"${WORK}/package/package.json"
  tar -czf "${WORK}/$1" -C "$WORK" package
}

# publish <version> <registry state> <tarball>...
publish() {
  local version="$1"
  printf '%s\n' "$2" >"${WORK}/registry"
  shift 2
  : >"${WORK}/published"
  (cd "$WORK" && NODE_AUTH_TOKEN=secret VERSION="$version" bash "$SCRIPT" "$@") >"${WORK}/out" 2>&1
}

pack a.tgz @o/a 1.2.3
pack b.tgz @o/b 1.2.3
pack a-next.tgz @o/a 1.2.3-next.0
pack unscoped.tgz a 1.2.3
echo x >"${WORK}/broken.tgz"

publish 1.2.3 empty a.tgz b.tgz
assert_eq "publishes" "0" "$?"
assert_eq "publishes every tarball as latest" \
  "$(printf '%s\n' "${WORK}/a.tgz --tag latest --ignore-scripts" "${WORK}/b.tgz --tag latest --ignore-scripts")" \
  "$(cat "${WORK}/published")"
assert_contains "points the scope at GitHub Packages" "$(cat "${WORK}/npmrc")" "@o:registry=https://npm.pkg.github.com"
assert_not_contains "does not write the token" "$(cat "${WORK}/npmrc")" "secret"

publish 1.2.3-next.0 other-versions a-next.tgz
assert_eq "publishes a pre-release" "0" "$?"
assert_contains "publishes a pre-release as next" "$(cat "${WORK}/published")" "--tag next"

publish 1.2.3 "@o/a@1.2.3" a.tgz b.tgz
assert_eq "re-running succeeds" "0" "$?"
assert_eq "skips what is published" "${WORK}/b.tgz --tag latest --ignore-scripts" "$(cat "${WORK}/published")"

publish 1.2.3 down a.tgz
assert_eq "stops when the registry cannot be read" "1" "$?"
assert_eq "publishes nothing then" "" "$(cat "${WORK}/published")"

publish 1.2.4 empty a.tgz
assert_eq "refuses another version" "1" "$?"
publish 1.2.3 empty a.tgz unscoped.tgz
assert_eq "refuses an unscoped package" "1" "$?"
assert_eq "checks every tarball before publishing" "" "$(cat "${WORK}/published")"
publish 1.2.3 empty broken.tgz
assert_eq "refuses a file that is not a package" "1" "$?"
publish 1.2.3 empty
assert_eq "refuses an empty artifact" "1" "$?"

finish
