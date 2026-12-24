---
status: completed
pipeline_phase: null
plan: null
base_ref: null
perspectives: null
max_refine_rounds: 3
retries_remaining: 1
check_command: 'bash tests/run.sh && docker run --rm -v "$PWD:/mnt" -w /mnt koalaman/shellcheck:stable -x scripts/*.sh scripts/lib/*.sh scripts/writers/*.sh tests/*.sh && docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12'
assignee: null
branch: task/1224-1845-publish-crates-to-crates-io
created_at: '2026-12-24T09:45:54Z'
updated_at: '2026-12-24T09:58:16Z'
---

# feat: publish crates to crates.io during a release

## Overview

Colophon publishes npm packages during a release, but a Rust workspace still
has to be published by hand. Add `publish-crates.yml`, which publishes the
crates of a workspace to crates.io with Trusted Publishing (a short-lived token
obtained through OIDC, no stored secret).

crates.io refuses a Trusted Publishing token to a run started by
`workflow_run`, which is how a release starts today. So a release can also run
inside the CI run of a push to the default branch, after CI's own jobs.

### `release-plan.yml`: also plan inside a push run

- Keep the `workflow_run` condition exactly as it is. Callers that use it need
  no change.
- Also run when `github.event_name` is `push` and `github.ref` is the default
  branch of the repository. The planned commit is then `github.sha`; under
  `workflow_run` it stays `github.event.workflow_run.head_sha`. Both the `sha`
  output and `HEAD_SHA` use it.
- In a push run colophon cannot see whether CI passed: the caller guarantees
  it by making the release job need its CI jobs. Say so in the workflow's
  header comment and in `docs/usage.md`.

### `publish-crates.yml` and `scripts/publish-crates.sh`

A reusable workflow called between `release-plan.yml` and
`release-publish.yml`. Inputs, all required strings:

- `version`: the version being released (release-plan's `version`)
- `sha`: the commit to publish (release-plan's `sha`)
- `environment`: the GitHub environment the job runs in. crates.io does not
  check the branch, so an environment limited to the default branch is what
  stops another branch from publishing. A caller cannot set `environment` on a
  job that calls a reusable workflow, hence the input.

The job has `contents: read` and `id-token: write`. It checks out the
repository at `sha` without keeping credentials, checks out colophon the way
`publish-npm.yml` does, gets the token with `rust-lang/crates-io-auth-action`
(pinned to `3268eb413133e2960fa4ae0e963ca76380c54cd9`, v1.0.6), and runs the
script with the token in `CARGO_REGISTRY_TOKEN`. Give the job a timeout of 30
minutes, the lifetime of the token.

The script:

- Reads the crates with `cargo metadata --no-deps --format-version 1`. The
  crates to publish are the workspace members whose `publish` is `null` or
  contains `crates-io`. Fail when there are none.
- Checks everything before it publishes anything: every such crate carries the
  version being released, and every one already exists on crates.io. Trusted
  Publishing cannot create a crate, so a crate that was never published fails
  with a message that says to publish its first version by hand and to
  configure its Trusted Publisher.
- Reads what is published from the sparse index
  (`https://index.crates.io/<prefix>/<name>`, lowercase, with the 1, 2, 3 and
  4+ character prefix rules). 404 means the crate does not exist. Any other
  failure stops the release. A version that is already there, yanked or not,
  is skipped, so that re-running after a partial failure is safe. When every
  crate is there, succeed without calling `cargo publish`.
- Publishes the rest in one `cargo publish --no-verify` with one `-p` for each
  crate. cargo (1.90 or later) orders them by dependency and waits for each to
  become available.
- Runs none of the caller's code while it holds the token: `--no-verify`
  builds nothing, and cargo runs from an empty directory outside the checkout
  with `--manifest-path`, so that the repository's `.cargo/config.toml` and
  `rust-toolchain.toml` are not read. State this in the header comment.

### Documentation

`docs/usage.md` gets a section on publishing crates, and `README.md` names
crates.io where it names npm packages. The section covers:

- A complete example. `ci.yml` calls the repository's own `release.yml`
  (`on: workflow_call`) in a job that needs `all-green`; `release.yml` runs
  plan, a `verify` job without the token (`cargo publish --dry-run
  --workspace` at the planned commit), `publish-crates.yml`, then
  `release-publish.yml`. Show the permissions each level must grant: the
  calling job in `ci.yml` grants the union, including `id-token: write`.
- The condition of the calling job:
  `!cancelled() && needs.all-green.result == 'success'`, on a push to the
  default branch only. Without a status function GitHub skips the job whenever
  any job upstream of `all-green` was skipped, such as a pull request title
  check in a push run.
- Why the release does not start from `workflow_run` here, and that a failed
  publish therefore turns the CI run red, though `all-green` stays green.
- `ci.yml` must not cancel runs in progress on the default branch, because
  that would stop a publish halfway.
- Setup: publish the first version of each crate by hand; create the
  environment, limited to the default branch, **before** the first release
  (GitHub creates a missing environment without any protection); on crates.io,
  add a Trusted Publisher to every crate with the repository, the environment,
  and the workflow file that starts the run: `ci.yml`, not `release.yml` and
  not colophon's file.
- As with npm, the tag and the GitHub Release come after the crates, and
  re-running the failed jobs is safe.

Out of scope: registries other than crates.io, publishing crates at different
versions, and switching any caller.

## Acceptance criteria

### Automated (pipeline-verified)

- [x] `tests/publish-crates.test.sh`, with fake `cargo` and `curl`: publishes every publishable crate in one `cargo publish --no-verify` call, and leaves out members with `publish = false` or another registry only
- [x] The same test: skips the crates whose version is in the index, and makes no `cargo publish` call when all of them are
- [x] The same test: publishes nothing and fails when a crate carries another version, when a crate was never published, when the index cannot be read, and when there is no publishable crate
- [x] The same test: cargo runs outside the checkout with `--manifest-path`, and the token is not printed
- [x] The same test: the index path is right for crate names of 1, 2, 3 and more characters
- [x] `tests/workflows.test.sh`: `release-plan.yml` keeps the whole `workflow_run` condition, accepts a push to the default branch, and takes the commit from the matching event
- [x] `tests/workflows.test.sh`: the job of `publish-crates.yml` runs in the `environment` input and has no permission beyond `contents: read` and `id-token: write`
- [x] shellcheck and actionlint pass

### Before merge (verified outside the check command)

- [x] Against a checkout of the public repository x7c1/frieze at version 0.1.0, which is on crates.io, the script reads the real index, skips all nine crates and succeeds
- [x] Against a throwaway copy of the same workspace set to 0.1.1, with a `cargo` wrapper that adds `--dry-run` to `cargo publish`, the script packages all nine crates and none of the fixtures or the example
- [x] The YAML examples for crates in `docs/usage.md`, extracted into a scratch repository with the placeholders filled in, pass actionlint
