#!/usr/bin/env bash
# Version arithmetic for release PR titles and tags.
#
# A repository picks one version scheme:
#
#   semver  — titles "Release vX.Y.Z", tags vX.Y.Z. The next version is
#             patch+1 by default; a person may promote the title to minor+1
#             (patch reset) or major+1 (minor and patch reset).
#             With a pre-release identifier such as `next`, a title may also
#             carry X.Y.Z-next.N, a trial of the coming X.Y.Z.
#   integer — titles "Release vN", tags vN. The next version is always N+1.
#
# Under semver, a legacy integer tag vN reads as N.0.0, so a repository that
# released v1..v7 can move to semver with v8.0.0 as a major bump.
#
# Every function here is pure text manipulation — no network, no git — so
# tests/version.test.sh can exercise them offline. Errors are printed as
# `::error::` lines on stderr and reported through a non-zero status.

# Succeed when the scheme can use the pre-release identifier. An empty one
# means the repository does not release pre-releases. The identifier goes into
# regular expressions, so nothing but letters and digits is accepted.
check_prerelease_id() {
  local scheme="$1" prerelease_id="$2"
  if [ -z "$prerelease_id" ]; then
    return 0
  fi
  if [ "$scheme" != semver ]; then
    printf "::error::A pre-release identifier needs the semver scheme, not '%s'.\n" "$scheme" >&2
    return 1
  fi
  if [[ ! "$prerelease_id" =~ ^[a-z][a-z0-9]*$ ]]; then
    printf "::error::Pre-release identifier '%s' is not lowercase letters and digits starting with a letter.\n" "$prerelease_id" >&2
    return 1
  fi
}

# Echo "MAJOR MINOR PATCH" for a semver tag (vX.Y.Z, or legacy vN), followed
# by N for vX.Y.Z-<prerelease_id>.N.
semver_from_tag() {
  local tag="$1" prerelease_id="${2:-}"
  if [[ "$tag" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    printf '%s %s %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
  elif [[ "$tag" =~ ^v([0-9]+)$ ]]; then
    printf '%s 0 0\n' "${BASH_REMATCH[1]}"
  elif [ -n "$prerelease_id" ] &&
    [[ "$tag" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)-${prerelease_id}\.(0|[1-9][0-9]*)$ ]]; then
    printf '%s %s %s %s\n' "${BASH_REMATCH[@]:1:4}"
  else
    printf "::error::Tag '%s' is neither vX.Y.Z%s nor vN.\n" \
      "$tag" "${prerelease_id:+, vX.Y.Z-${prerelease_id}.N}" >&2
    return 1
  fi
}

# Succeed for a version or tag that is a pre-release.
is_prerelease() {
  [[ "$1" == *-* ]]
}

# Echo N for an integer tag vN.
integer_from_tag() {
  local tag="$1"
  if [[ "$tag" =~ ^v([0-9]+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    printf "::error::Tag '%s' is not vN, as the integer scheme requires.\n" "$tag" >&2
    return 1
  fi
}

# The release PR title for a version.
release_title() {
  printf 'Release v%s\n' "$1"
}

# Echo the version a release PR title carries, or fail when the title does
# not match the scheme.
version_from_title() {
  local scheme="$1" title="$2" prerelease_id="${3:-}"
  check_prerelease_id "$scheme" "$prerelease_id" || return 1
  case "$scheme" in
    semver)
      if [[ "$title" =~ ^Release\ v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
      fi
      if [ -n "$prerelease_id" ] &&
        [[ "$title" =~ ^Release\ v([0-9]+\.[0-9]+\.[0-9]+-${prerelease_id}\.(0|[1-9][0-9]*))$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
      fi
      if [ -n "$prerelease_id" ]; then
        printf "::error::Release PR title '%s' matches neither 'Release vX.Y.Z' nor 'Release vX.Y.Z-%s.N'.\n" "$title" "$prerelease_id" >&2
      else
        printf "::error::Release PR title '%s' does not match 'Release vX.Y.Z'.\n" "$title" >&2
      fi
      return 1
      ;;
    integer)
      if [[ "$title" =~ ^Release\ v([0-9]+)$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
      fi
      printf "::error::Release PR title '%s' does not match 'Release vN'.\n" "$title" >&2
      return 1
      ;;
    *)
      unknown_scheme "$scheme"
      ;;
  esac
}

# The version a new release PR starts from: patch+1 (semver) or N+1
# (integer) of the last tag, or the next pre-release when the last tag is a
# pre-release. Without a tag, semver starts at 0.1.0 and integer at 1.
default_next_version() {
  local scheme="$1" last_tag="$2" prerelease_id="${3:-}"
  local parts major minor patch n
  check_prerelease_id "$scheme" "$prerelease_id" || return 1
  case "$scheme" in
    semver)
      if [ -z "$last_tag" ]; then
        printf '0.1.0\n'
        return 0
      fi
      parts=$(semver_from_tag "$last_tag" "$prerelease_id") || return 1
      read -r major minor patch n <<<"$parts"
      if [ -n "$n" ]; then
        printf '%s.%s.%s-%s.%s\n' "$major" "$minor" "$patch" "$prerelease_id" "$((n + 1))"
        return 0
      fi
      printf '%s.%s.%s\n' "$major" "$minor" "$((patch + 1))"
      ;;
    integer)
      if [ -z "$last_tag" ]; then
        printf '1\n'
        return 0
      fi
      n=$(integer_from_tag "$last_tag") || return 1
      printf '%s\n' "$((n + 1))"
      ;;
    *)
      unknown_scheme "$scheme"
      ;;
  esac
}

# Succeed when going from last_tag to version is one allowed step. Without
# a tag, the baseline is v0.0.0 (semver) or v0 (integer).
#
# last_stable is the last tag that is not a pre-release. It matters only with
# a pre-release identifier, when last_tag may be a pre-release.
check_transition() {
  local scheme="$1" last_tag="$2" version="$3" prerelease_id="${4:-}" last_stable="${5:-}"
  check_prerelease_id "$scheme" "$prerelease_id" || return 1
  case "$scheme" in
    semver)
      if [ -n "$prerelease_id" ]; then
        check_prerelease_transition "$last_tag" "$version" "$prerelease_id" "$last_stable"
      else
        check_semver_transition "${last_tag:-v0.0.0}" "$version"
      fi
      ;;
    integer) check_integer_transition "${last_tag:-v0}" "$version" ;;
    *) unknown_scheme "$scheme" ;;
  esac
}

# The transitions of a repository that releases pre-releases.
#
# X.Y.Z, with or without the pre-release part, is one step from the last
# stable release. It never goes below the last pre-release's X.Y.Z, and
# pre-releases of one X.Y.Z count up from 0 without a gap.
check_prerelease_transition() {
  local last_tag="$1" version="$2" prerelease_id="$3" last_stable="$4"
  local parts new_major new_minor new_patch new_n
  local last_major=0 last_minor=0 last_patch=0 last_n="" expected=0

  if ! parts=$(semver_from_tag "v${version}" "$prerelease_id" 2>/dev/null) || [[ "$version" != *.*.* ]]; then
    printf "::error::Version '%s' is neither X.Y.Z nor X.Y.Z-%s.N.\n" "$version" "$prerelease_id" >&2
    return 1
  fi
  read -r new_major new_minor new_patch new_n <<<"$parts"

  check_semver_transition "${last_stable:-v0.0.0}" "${new_major}.${new_minor}.${new_patch}" || return 1

  if [ -n "$last_tag" ]; then
    parts=$(semver_from_tag "$last_tag" "$prerelease_id") || return 1
    read -r last_major last_minor last_patch last_n <<<"$parts"
  fi

  if [ -n "$last_n" ]; then
    if ((new_major < last_major ||
      (new_major == last_major && new_minor < last_minor) ||
      (new_major == last_major && new_minor == last_minor && new_patch < last_patch))); then
      printf '::error::Disallowed version transition %s -> v%s. It goes back to a version before the last pre-release.\n' \
        "$last_tag" "$version" >&2
      return 1
    fi
    if ((new_major == last_major && new_minor == last_minor && new_patch == last_patch)); then
      expected=$((last_n + 1))
    fi
  fi

  if [ -n "$new_n" ] && [ "$new_n" -ne "$expected" ]; then
    printf '::error::Disallowed version transition %s -> v%s. The next pre-release of %s.%s.%s is %s.%s.\n' \
      "${last_tag:-no tag}" "$version" "$new_major" "$new_minor" "$new_patch" "$prerelease_id" "$expected" >&2
    return 1
  fi
}

check_semver_transition() {
  local base_tag="$1" version="$2"
  local parts cur_major cur_minor cur_patch new_major new_minor new_patch

  if [[ ! "$version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    printf "::error::Version '%s' is not X.Y.Z.\n" "$version" >&2
    return 1
  fi
  new_major="${BASH_REMATCH[1]}"
  new_minor="${BASH_REMATCH[2]}"
  new_patch="${BASH_REMATCH[3]}"

  parts=$(semver_from_tag "$base_tag") || return 1
  read -r cur_major cur_minor cur_patch <<<"$parts"

  if [ "$new_major" -eq "$cur_major" ] && [ "$new_minor" -eq "$cur_minor" ] &&
    [ "$new_patch" -eq "$((cur_patch + 1))" ]; then
    return 0
  fi
  if [ "$new_major" -eq "$cur_major" ] && [ "$new_minor" -eq "$((cur_minor + 1))" ] &&
    [ "$new_patch" -eq 0 ]; then
    return 0
  fi
  if [ "$new_major" -eq "$((cur_major + 1))" ] && [ "$new_minor" -eq 0 ] &&
    [ "$new_patch" -eq 0 ]; then
    return 0
  fi

  printf '::error::Disallowed version transition %s -> v%s. Only patch+1, minor+1 (with patch=0), or major+1 (with minor=0 and patch=0) are accepted.\n' \
    "$base_tag" "$version" >&2
  return 1
}

check_integer_transition() {
  local base_tag="$1" version="$2"
  local current

  if [[ ! "$version" =~ ^[0-9]+$ ]]; then
    printf "::error::Version '%s' is not an integer.\n" "$version" >&2
    return 1
  fi
  current=$(integer_from_tag "$base_tag") || return 1

  if [ "$version" -eq "$((current + 1))" ]; then
    return 0
  fi
  printf '::error::Disallowed version transition %s -> v%s. Only v%s is accepted.\n' \
    "$base_tag" "$version" "$((current + 1))" >&2
  return 1
}

unknown_scheme() {
  printf "::error::Unknown version scheme '%s'; expected 'semver' or 'integer'.\n" "$1" >&2
  return 1
}
