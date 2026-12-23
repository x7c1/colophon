#!/usr/bin/env bash
set -euo pipefail

# Publish npm package tarballs to GitHub Packages.
#
# Usage:
#   publish-npm.sh <tarball> [tarball ...]
#
# Every tarball is checked before the first one is published: its package
# must be scoped, as GitHub Packages requires, and carry the version being
# released. A version already in the registry is skipped, so re-running after
# a partial failure is safe.
#
# A pre-release version is published under the dist-tag `next`, any other
# under `latest`.
#
# Environment variables:
#   NODE_AUTH_TOKEN - a token that may write packages (required).
#   VERSION         - the version being released, e.g. 1.2.3 (required).

REGISTRY="npm.pkg.github.com"

main() {
  if [ "$#" -eq 0 ]; then
    echo "::error::No package tarball to publish. The artifact must hold at least one .tgz made by npm pack." >&2
    return 1
  fi
  : "${NODE_AUTH_TOKEN:?NODE_AUTH_TOKEN is required}"
  local version="${VERSION:?VERSION is required}"
  local dist_tag=latest
  if [[ "$version" == *-* ]]; then
    dist_tag=next
  fi

  local tarball name
  local names=()
  for tarball in "$@"; do
    name=$(checked_name "$tarball" "$version")
    names+=("$name")
  done

  NPM_CONFIG_USERCONFIG=$(mktemp)
  export NPM_CONFIG_USERCONFIG
  trap 'rm -f "$NPM_CONFIG_USERCONFIG"' EXIT
  # npm expands the variable itself, so the token is not written to disk.
  # shellcheck disable=SC2016
  printf '//%s/:_authToken=${NODE_AUTH_TOKEN}\n' "$REGISTRY" >"$NPM_CONFIG_USERCONFIG"
  for name in "${names[@]}"; do
    printf '%s:registry=https://%s\n' "${name%%/*}" "$REGISTRY" >>"$NPM_CONFIG_USERCONFIG"
  done

  local i=0 published
  for tarball in "$@"; do
    name="${names[$i]}"
    i=$((i + 1))
    published=$(is_published "$name" "$version")
    if [ "$published" = true ]; then
      echo "${name}@${version} is already in the registry; skipping it."
      continue
    fi
    echo "Publishing ${name}@${version} under the dist-tag ${dist_tag}."
    npm publish "$(realpath "$tarball")" --tag "$dist_tag" --ignore-scripts
  done
}

# Echo the name of the package in a tarball, or fail when it cannot be
# published as the version.
checked_name() {
  local tarball="$1" version="$2"
  local manifest name actual

  if ! manifest=$(tar -xOzf "$tarball" package/package.json); then
    printf "::error::%s is not an npm package tarball.\n" "$tarball" >&2
    return 1
  fi
  name=$(jq -r '.name // ""' <<<"$manifest")
  actual=$(jq -r '.version // ""' <<<"$manifest")

  if [[ ! "$name" =~ ^@[a-z0-9][a-z0-9._-]*/[a-z0-9][a-z0-9._-]*$ ]]; then
    printf "::error::%s holds '%s', which is not a scoped package name.\n" "$tarball" "$name" >&2
    return 1
  fi
  if [ "$actual" != "$version" ]; then
    printf "::error::%s holds %s@%s, but %s is being released.\n" "$tarball" "$name" "$actual" "$version" >&2
    return 1
  fi
  printf '%s\n' "$name"
}

# Echo whether the registry has the version. Only a "not found" answer counts
# as absent: any other failure stops the release.
is_published() {
  local name="$1" version="$2"
  local errors found
  errors=$(mktemp)

  if found=$(npm view "${name}@${version}" version 2>"$errors"); then
    rm -f "$errors"
    # npm prints nothing when the package exists without this version.
    if [ -n "$found" ]; then echo true; else echo false; fi
    return 0
  fi
  if grep -q 'E404' "$errors"; then
    rm -f "$errors"
    echo false
    return 0
  fi
  cat "$errors" >&2
  rm -f "$errors"
  printf "::error::Could not check whether %s@%s is already published.\n" "$name" "$version" >&2
  return 1
}

main "$@"
