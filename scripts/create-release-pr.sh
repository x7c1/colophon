#!/usr/bin/env bash
set -euo pipefail

# Open or refresh the one rolling release PR.
#
# Run from the root of the caller's repository, checked out with full
# history and a token that may push branches.
#
# The PR title carries the next version ("Release v0.2.0"). The first run
# after a release opens a PR at the default next version; later runs reuse
# the open PR's title and head branch, so a person can promote the title
# (patch -> minor/major, or a pre-release -> stable) and the next run keeps
# it. Every run rebuilds the head branch from main and writes the version on
# top, so the PR always reflects main.
#
# The release PR stays a draft until a person decides to release by marking
# it ready for review. Every run leaves it a draft: a new PR opens as one, and
# an open PR that is ready for review is turned back into one, because the
# decision was made on content this run replaces.
#
# Environment variables:
#   GH_TOKEN        - GitHub token (required).
#   COLOPHON_SCHEME - semver | integer (required).
#   COLOPHON_PRERELEASE_ID - the identifier of pre-releases, e.g. next.
#                     Empty when the repository has none.
#   COLOPHON_WRITER and friends - see lib/writer.sh.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/version.sh
source "${SCRIPT_DIR}/lib/version.sh"
# shellcheck source=scripts/lib/summary.sh
source "${SCRIPT_DIR}/lib/summary.sh"
# shellcheck source=scripts/lib/changelog.sh
source "${SCRIPT_DIR}/lib/changelog.sh"
# shellcheck source=scripts/lib/github.sh
source "${SCRIPT_DIR}/lib/github.sh"
# shellcheck source=scripts/lib/writer.sh
source "${SCRIPT_DIR}/lib/writer.sh"

main() {
  local scheme="${COLOPHON_SCHEME:?COLOPHON_SCHEME is required}"
  local prerelease_id="${COLOPHON_PRERELEASE_ID:-}"
  local pr_number last_tag last_stable previous version branch repo_url changelog summary title

  # Everything this script describes is main. On a title edit the checkout
  # is the PR's merge ref instead, so start from origin/main before reading
  # history.
  git fetch origin main --tags
  git checkout --detach origin/main

  pr_number=$(find_open_release_pr)
  last_tag=$(last_version_tag)
  last_stable=$(last_stable_tag)
  repo_url=$(gh repo view --json url --jq '.url')

  if [ -n "$pr_number" ]; then
    title=$(gh pr view "$pr_number" --json title --jq '.title')
    version=$(version_from_title "$scheme" "$title" "$prerelease_id")
    branch=$(gh pr view "$pr_number" --json headRefName --jq '.headRefName')
    summary=$(preserved_summary "$pr_number")
    echo "Updating release PR #${pr_number} on ${branch} for v${version}"
  else
    version=$(default_next_version "$scheme" "$last_tag" "$prerelease_id")
    branch="release/since-$(date -u +'%Y-%m-%d-%H%M')"
    summary=$(summary_placeholder)
    echo "Opening ${branch} for v${version}"
  fi

  # The same check the validate workflow runs, so this script never
  # publishes a title that check rejects.
  check_transition "$scheme" "$last_tag" "$version" "$prerelease_id" "$last_stable"

  # A stable release describes everything since the last stable one, the
  # changes of its own pre-releases included.
  previous="$last_tag"
  if ! is_prerelease "$version"; then
    previous="$last_stable"
  fi
  changelog=$(generate_changelog "$previous" "$repo_url")

  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
  git checkout -B "$branch" origin/main
  apply_version "$scheme" "$version"
  git add -A
  git commit --allow-empty -m "$(release_title "$version")"

  local body
  body=$(render_pr_body "$branch" "$version" "$previous" "$changelog" "$repo_url" "$summary")

  if [ -n "$pr_number" ]; then
    # Before the push, so the push's `synchronize` event already sees a draft.
    ensure_draft "$pr_number"
    git push origin "$branch" --force
    gh pr edit "$pr_number" --body "$body"
  else
    ensure_release_label
    # A failed earlier run may have left the branch behind.
    git push origin "$branch" --force
    gh pr create --draft --title "$(release_title "$version")" --label "$RELEASE_LABEL" \
      --head "$branch" --body "$body"
  fi
}

# Turn the PR back into a draft unless it already is one.
ensure_draft() {
  local pr_number="$1"
  local is_draft

  # A failed read must not pass for "already a draft": the refresh would
  # then leave a stale decision to release on the new content.
  if ! is_draft=$(gh pr view "$pr_number" --json isDraft --jq '.isDraft'); then
    echo "::error::Could not read whether release PR #${pr_number} is a draft." >&2
    return 1
  fi

  case "$is_draft" in
    true) ;;
    false)
      echo "Turning release PR #${pr_number} back into a draft"
      gh pr ready "$pr_number" --undo
      ;;
    *)
      echo "::error::Unexpected draft state '${is_draft}' for release PR #${pr_number}." >&2
      return 1
      ;;
  esac
}

# The summary region of the PR's current body, or a fresh placeholder.
preserved_summary() {
  local pr_number="$1"
  local body summary

  # A failed fetch must not read as "no summary yet": the edit below would
  # then replace a hand-written summary with the placeholder.
  if ! body=$(gh pr view "$pr_number" --json body --jq '.body'); then
    echo "::error::Could not read the body of release PR #${pr_number}; refusing to regenerate it." >&2
    return 1
  fi

  summary=$(summary_region "$body")
  if [ -z "$summary" ]; then
    summary_placeholder
    return 0
  fi
  printf '%s\n' "$summary"
}

# The summary, the marker, the changelog, and a compare link against the
# release branch (rewritten to the tag once the release is published).
render_pr_body() {
  local branch="$1" version="$2" previous="$3" changelog="$4" repo_url="$5" summary="$6"
  local compare=""

  if [ -n "$previous" ]; then
    compare="## Changelog

- [${previous}...v${version}](${repo_url}/compare/${previous}...${branch})"
  fi

  cat <<EOF
${summary}

$(changelog_marker)

${changelog}

${compare}
EOF
}

main "$@"
