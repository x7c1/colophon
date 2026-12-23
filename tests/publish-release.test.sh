#!/usr/bin/env bash
set -uo pipefail

# Tests for scripts/publish-release.sh against a local repository and a fake
# `gh` that records how the release is created.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/assert.sh
source "${TESTS_DIR}/assert.sh"

SCRIPT="${TESTS_DIR}/../scripts/publish-release.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "${WORK}/bin"
cat >"${WORK}/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  "repo view") echo "https://github.com/o/r" ;;
  "release view") exit 1 ;;
  "release create") printf '%s\n' "$*" >"${WORK}/create" ;;
  "pr view")
    case "$*" in
      *"--json headRefName"*) echo "release/x" ;;
      *"--json body"*) printf '%s\n' '## Summary' '' 'Text.' '' '<!-- changelog:auto -->' ;;
    esac
    ;;
  "pr edit") cat >/dev/null ;;
  *) echo "fake gh: unexpected $*" >&2; exit 1 ;;
esac
EOF
chmod +x "${WORK}/bin/gh"
export WORK PATH="${WORK}/bin:${PATH}" GH_TOKEN=fake RUNNER_TEMP="$WORK"

git init -q -b main "${WORK}/repo"
cd "${WORK}/repo" || exit 1
git config user.name test
git config user.email test@example.com
for tag in v0.1.0 v0.1.1-next.0 head; do
  git commit -q --allow-empty -m "$tag"
  if [ "$tag" != head ]; then
    git tag "$tag"
  fi
done

publish() {
  HEAD_SHA=$(git rev-parse HEAD) TAG="$1" PR_NUMBER=1 bash "$SCRIPT" >"${WORK}/out" 2>&1
}

publish v0.1.1-next.1
assert_eq "publishes a pre-release" "0" "$?"
assert_contains "marks it as a pre-release" "$(cat "${WORK}/create")" "--prerelease"
assert_contains "compares with the last pre-release" \
  "$(cat "${WORK}/colophon-release-notes.md")" "compare/v0.1.1-next.0...v0.1.1-next.1"

publish v0.1.1
assert_eq "publishes a stable release" "0" "$?"
assert_not_contains "does not mark it as a pre-release" "$(cat "${WORK}/create")" "--prerelease"
assert_contains "compares with the last stable release" \
  "$(cat "${WORK}/colophon-release-notes.md")" "compare/v0.1.0...v0.1.1)"

finish
