#!/usr/bin/env bash
set -uo pipefail

# Checks that colophon's own workflows and the validate workflow leave a draft
# release PR alone and run on it once it is marked ready for review, and which
# runs release-plan accepts and what publish-crates may do.

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/assert.sh
source "${TESTS_DIR}/assert.sh"

WORKFLOWS="${TESTS_DIR}/../.github/workflows"
SKIP_DRAFT_RELEASE="if: \${{ !(github.event_name == 'pull_request' && github.event.pull_request.draft && startsWith(github.head_ref, 'release/')) }}"

# The body of one job in a workflow: its lines up to the next job.
job() {
  awk -v job="  $2:" '
    $0 == job { found = 1; print; next }
    found && /^  [^ #]/ { exit }
    found { print }
  ' "${WORKFLOWS}/$1"
}

assert_contains "self-validate runs on ready_for_review" \
  "$(cat "${WORKFLOWS}/self-validate.yml")" "ready_for_review"
assert_contains "ci runs on ready_for_review" \
  "$(cat "${WORKFLOWS}/ci.yml")" "ready_for_review"
assert_not_contains "ci runs on pushes to main only, not to a release branch" \
  "$(cat "${WORKFLOWS}/ci.yml")" '"**"'
assert_contains "ci test skips a draft release PR" "$(job ci.yml test)" "$SKIP_DRAFT_RELEASE"
assert_contains "ci lint skips a draft release PR" "$(job ci.yml lint)" "$SKIP_DRAFT_RELEASE"
assert_not_contains "ci.yml ci-green still runs on a draft release PR" \
  "$(job ci.yml ci-green)" "pull_request.draft"
assert_contains "validate passes the draft flag to the gate" \
  "$(job validate-release-pr.yml release-pr)" "PR_DRAFT: \${{ github.event.pull_request.draft }}"
assert_contains "validate gates on the title and the draft flag" \
  "$(job validate-release-pr.yml release-pr)" "release-pr-gate.sh \"\$PR_TITLE\" \"\$PR_DRAFT\""

# The lines nested under a key of a job.
job_block() {
  job "$1" "$2" | awk -v key="    $3:" '
    index($0, key) == 1 { found = 1; next }
    found && /^    [^ ]/ { exit }
    found { sub(/^ +/, ""); print }
  '
}

PLAN_CONDITION="(github.event_name == 'workflow_run' &&
github.event.workflow_run.conclusion == 'success' &&
github.event.workflow_run.event == 'push' &&
github.event.workflow_run.head_branch == github.event.repository.default_branch &&
github.event.workflow_run.head_repository.full_name == github.repository) ||
(github.event_name == 'push' &&
github.ref == format('refs/heads/{0}', github.event.repository.default_branch))"

assert_eq "plan accepts a green CI run or a push, on the default branch only" \
  "$PLAN_CONDITION" "$(job_block release-plan.yml plan if)"
assert_contains "plan takes the commit from the matching event" "$(job_block release-plan.yml plan env)" \
  "HEAD_SHA: \${{ github.event_name == 'push' && github.sha || github.event.workflow_run.head_sha }}"
assert_contains "plan outputs the same commit" \
  "$(job_block release-plan.yml plan outputs)" "sha: \${{ env.HEAD_SHA }}"
assert_eq "plan sets the commit once" "1" "$(grep -c "HEAD_SHA:" "${WORKFLOWS}/release-plan.yml")"

assert_contains "publish-crates runs in the environment input" \
  "$(job publish-crates.yml publish)" "
    environment: \${{ inputs.environment }}
"
assert_eq "publish-crates has no other permission" "contents: read
id-token: write" "$(job_block publish-crates.yml publish permissions)"

finish
