#!/usr/bin/env bash
set -euo pipefail

# Publish the crates of a Cargo workspace to crates.io.
#
# Usage:
#   publish-crates.sh <repository>
#
# Every publishable crate is checked before anything is published: it must
# carry the version being released, and exist on crates.io, because Trusted
# Publishing cannot create a crate. A version already in the index is skipped,
# so re-running after a partial failure is safe.
#
# None of the repository's code runs while the token is held: --no-verify
# builds nothing, and cargo runs from an empty directory with --manifest-path,
# so it does not read the repository's .cargo/config.toml or
# rust-toolchain.toml.
#
# Environment variables:
#   CARGO_REGISTRY_TOKEN - a token that may publish the crates (required).
#   VERSION              - the version being released, e.g. 1.2.3 (required).

INDEX="https://index.crates.io"

main() {
  local repository="${1:?the path of the repository is required}"
  : "${CARGO_REGISTRY_TOKEN:?CARGO_REGISTRY_TOKEN is required}"
  local version="${VERSION:?VERSION is required}"
  local manifest
  manifest="$(realpath "$repository")/Cargo.toml"

  WORK_DIR=$(mktemp -d)
  trap 'rm -rf "$WORK_DIR"' EXIT
  mkdir "${WORK_DIR}/empty"
  cd "${WORK_DIR}/empty"

  local crates
  crates=$(publishable_crates "$manifest")
  if [ -z "$crates" ]; then
    echo "::error::No crate to publish. The workspace must have a member that may be published to crates.io." >&2
    return 1
  fi

  local name actual
  while read -r name actual; do
    if [ "$actual" != "$version" ]; then
      printf "::error::The crate %s is at %s, but %s is being released.\n" "$name" "$actual" "$version" >&2
      return 1
    fi
  done <<<"$crates"

  local published
  local packages=()
  while read -r name actual; do
    published=$(is_published "$name" "$version")
    if [ "$published" = true ]; then
      echo "${name}@${version} is already on crates.io; skipping it."
    else
      packages+=(-p "$name")
    fi
  done <<<"$crates"

  if [ "${#packages[@]}" -eq 0 ]; then
    echo "Every crate is already on crates.io; nothing to publish."
    return 0
  fi
  # One call for all of them: cargo orders the crates by dependency and waits
  # for each to become available. It refuses crates whose `publish` fields
  # differ unless the registry is named.
  cargo publish --no-verify --registry crates-io --manifest-path "$manifest" "${packages[@]}"
}

# Echo "<name> <version>" for each workspace member that may go to crates.io.
publishable_crates() {
  local metadata
  metadata=$(cargo metadata --no-deps --format-version 1 --manifest-path "$1") || return 1
  jq -r '
    .packages[]
    | select(.publish == null or (.publish | index("crates-io")))
    | "\(.name) \(.version)"
  ' <<<"$metadata"
}

# Echo whether crates.io has the version, yanked or not. Fails when the crate
# does not exist, or when the index cannot be read.
is_published() {
  local name="$1" version="$2"
  local entries="${WORK_DIR}/entries" status

  if ! status=$(curl -sS --retry 3 -o "$entries" -w '%{http_code}' "${INDEX}/$(index_path "$name")"); then
    status="no answer"
  fi
  if [ "$status" = 404 ]; then
    printf "::error::The crate %s is not on crates.io, and Trusted Publishing cannot create it. Publish its first version by hand and configure its Trusted Publisher.\n" "$name" >&2
    return 1
  fi
  # The index holds one JSON object per line, one for each version.
  if [ "$status" != 200 ] ||
    ! jq -s --arg version "$version" 'any(.[]; .vers == $version)' "$entries"; then
    printf "::error::Could not check whether %s@%s is already published (%s).\n" "$name" "$version" "$status" >&2
    return 1
  fi
}

# Echo the path of a crate in the index, which depends on the name's length.
index_path() {
  local name="${1,,}"
  case "${#name}" in
    1 | 2) printf '%s/%s\n' "${#name}" "$name" ;;
    3) printf '3/%s/%s\n' "${name:0:1}" "$name" ;;
    *) printf '%s/%s/%s\n' "${name:0:2}" "${name:2:2}" "$name" ;;
  esac
}

main "$@"
