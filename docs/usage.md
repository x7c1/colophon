# Usage

Colophon is a set of reusable workflows. A repository calls them from three small
workflows of its own and pins them by commit SHA.

| Workflow | Called on | Does |
|---|---|---|
| `release-pr.yml` | `push`, `pull_request` (`edited`), `workflow_dispatch` | Opens or refreshes the release PR |
| `validate-release-pr.yml` | `pull_request` | Checks the release PR's title and summary once it is ready for review |
| `release-plan.yml` | `workflow_run` of CI, or inside the CI run of a push | Decides whether the commit CI judged is a release |
| `publish-npm.yml` | between `release-plan.yml` and `release-publish.yml`, optional | Publishes npm packages to GitHub Packages |
| `publish-crates.yml` | between `release-plan.yml` and `release-publish.yml`, optional | Publishes crates to crates.io |
| `release-publish.yml` | after `release-plan.yml` | Tags the commit and publishes the GitHub Release |

## How a release goes

1. Every push to the default branch opens or refreshes one PR titled
   `Release v<next>`, labelled `release`, on a branch named `release/...`. The
   branch is the default branch plus one commit that writes the version into
   your files. The PR opens as a draft: an open release PR does not mean
   anyone has decided to release it.
   While it is a draft, the validate check passes without judging it, and CI
   can skip it too (see [Calling the workflows](#calling-the-workflows)).
2. The next version is the patch after the last tag. To release a minor or
   major instead, edit the PR title (`Release v0.3.4` → `Release v0.4.0`); the
   next refresh keeps it.
3. Write the release summary in the PR body, above the
   `<!-- changelog:auto -->` marker, and delete the
   `<!-- release-summary:todo -->` comment. The summary becomes the GitHub
   Release body; the changelog below the marker is regenerated on every
   refresh.
4. When you decide to release, mark the PR ready for review. That runs CI and
   the validate check on it. Any refresh (a push to the default branch, a
   title edit, or a manual run) turns the PR back into a draft, because the
   content you decided on has changed: review the new content and mark it
   ready again.
5. Squash-merge the PR. When CI passes on the merge commit, the commit is
   tagged `v<version>` and the GitHub Release is published.

## Version schemes

| `version-scheme` | Title and tag | Allowed next versions |
|---|---|---|
| `semver` | `Release v1.2.3`, `v1.2.3` | patch+1, minor+1 with patch 0, major+1 with minor and patch 0 |
| `integer` | `Release v8`, `v8` | N+1 only |

Without a tag, `semver` starts at `0.1.0` and `integer` at `1`. Under `semver`,
an earlier integer tag `vN` reads as `N.0.0`, so a repository that released
`v1`…`v7` can move to semver with `v8.0.0` (or `v7.0.1`).

### Pre-releases

A repository that tries a version out before settling it passes
`prerelease-id`, for example `next`, to `release-pr.yml`,
`validate-release-pr.yml` and `release-plan.yml`. It needs the `semver` scheme.
Titles and tags may then also be `Release v1.2.3-next.0` and `v1.2.3-next.0`, a
trial of the coming `1.2.3`.

| Last release | Default next version | Also allowed, by editing the title |
|---|---|---|
| `v0.1.0` | `0.1.1` | `0.2.0`, `1.0.0`, and `0.1.1-next.0`, `0.2.0-next.0`, `1.0.0-next.0` |
| `v0.1.1-next.0` (after `v0.1.0`) | `0.1.1-next.1` | `0.1.1`, `0.2.0`, `1.0.0`, and `0.2.0-next.0`, `1.0.0-next.0` |

- A pre-release is published as a GitHub pre-release, so it does not become
  the latest release
- The changelog of a pre-release starts at the last tag; that of a stable
  release starts at the last stable tag, so it includes the changes of its
  pre-releases
- The `gnome-extension` writer refuses a pre-release, because
  extensions.gnome.org allows no hyphen in `version-name`
- A repository that already released pre-releases without colophon tags the
  last one (`v0.1.0-next.1`) before the first run, so that the next version
  continues from it

## Version writers

The release PR's commit writes the version into your files with
`version-writer`:

| `version-writer` | Writes |
|---|---|
| `none` | Nothing (the commit is empty) |
| `gnome-extension` | `version-file`, a GNOME Shell extension's `metadata.json`. `integer` sets `version`; `semver` sets `version-name` to the version and adds one to `version`, which extensions.gnome.org requires to grow with every upload |
| `command` | Whatever `version-command` does. It runs in the repository root with the version in `COLOPHON_VERSION` |

## Calling the workflows

Replace `<sha>` with a colophon commit. Let Dependabot (`github-actions`)
propose updates.

```yaml
# .github/workflows/release-pr.yml
name: Release PR
on:
  push:
    branches: [main]
  pull_request:
    types: [edited]
  workflow_dispatch:
jobs:
  release-pr:
    permissions:
      contents: write
      pull-requests: write
    uses: x7c1/colophon/.github/workflows/release-pr.yml@<sha>
    with:
      version-scheme: semver
      version-writer: gnome-extension
      version-file: dist/metadata.json
```

```yaml
# .github/workflows/validate-release-pr.yml
name: Validate Release PR
on:
  pull_request:
    types: [opened, edited, synchronize, reopened, ready_for_review]
jobs:
  validate:
    permissions:
      contents: read
    uses: x7c1/colophon/.github/workflows/validate-release-pr.yml@<sha>
    with:
      version-scheme: semver
```

```yaml
# .github/workflows/release.yml
name: Release
on:
  workflow_run:
    workflows: ["CI"]
    types: [completed]
    branches: [main]
jobs:
  plan:
    permissions:
      contents: read
      pull-requests: read
    uses: x7c1/colophon/.github/workflows/release-plan.yml@<sha>
    with:
      version-scheme: semver

  # Optional: build release assets at the planned commit and upload them.
  build:
    needs: plan
    if: needs.plan.outputs.released == 'true'
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@<sha>
        with:
          ref: ${{ needs.plan.outputs.sha }}
      - run: make dist   # your build
      - uses: actions/upload-artifact@<sha>
        with:
          name: release-assets
          path: dist/*.zip

  publish:
    needs: [plan, build]
    if: needs.plan.outputs.released == 'true'
    permissions:
      contents: write
      pull-requests: write
    uses: x7c1/colophon/.github/workflows/release-publish.yml@<sha>
    with:
      tag: ${{ needs.plan.outputs.tag }}
      sha: ${{ needs.plan.outputs.sha }}
      pr-number: ${{ needs.plan.outputs.pr-number }}
      artifact-name: release-assets
```

`release-plan.yml` outputs `released`, `version`, `tag`, `sha`, and
`pr-number`.

Colophon cannot keep your own CI off the draft release PR, so skip it in your
CI workflow: add `ready_for_review` to its `pull_request` types, so that
marking the PR ready runs everything on it, and give each job a condition that
skips a draft PR whose branch starts with `release/`. The branch name is in the
event from the start, unlike the `release` label, which is added after the PR
opens. Other draft PRs still run CI. An aggregate job that accepts `skipped`
(such as an `all-green` job required by a ruleset) keeps passing on the draft.

```yaml
# .github/workflows/ci.yml
name: CI
on:
  push:
    branches: [main]
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
jobs:
  test:
    # A draft release PR is not judged until someone marks it ready for review.
    if: ${{ !(github.event_name == 'pull_request' && github.event.pull_request.draft && startsWith(github.head_ref, 'release/')) }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<sha>
      - run: make test   # your checks
```

## Publishing npm packages

`publish-npm.yml` publishes packages to GitHub Packages during the release. A
job of yours builds and packs them, and the workflow publishes the tarballs.
The token that may write packages is therefore never in a job that runs your
build. Packages for other registries are not supported.

```yaml
# .github/workflows/release.yml, with the `plan` job from above
  pack:
    needs: plan
    if: needs.plan.outputs.released == 'true'
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@<sha>
        with:
          ref: ${{ needs.plan.outputs.sha }}
          persist-credentials: false
      - uses: actions/setup-node@<sha>
        with:
          node-version: 24
      - run: npm ci
      - run: npm run build
      - run: mkdir packed && npm pack --workspaces --pack-destination packed
      - uses: actions/upload-artifact@<sha>
        with:
          name: npm-packages
          path: packed/*.tgz

  npm:
    needs: [plan, pack]
    permissions:
      contents: read
      packages: write
    uses: x7c1/colophon/.github/workflows/publish-npm.yml@<sha>
    with:
      version: ${{ needs.plan.outputs.version }}
      artifact-name: npm-packages

  publish:
    needs: [plan, npm]
    permissions:
      contents: write
      pull-requests: write
    uses: x7c1/colophon/.github/workflows/release-publish.yml@<sha>
    with:
      tag: ${{ needs.plan.outputs.tag }}
      sha: ${{ needs.plan.outputs.sha }}
      pr-number: ${{ needs.plan.outputs.pr-number }}
```

- Every package must carry the version being released. Write it with the
  `command` writer, for example
  `npm version "$COLOPHON_VERSION" --no-git-tag-version --workspaces`
- A version with a pre-release part, such as `1.2.3-next.0`, gets the dist-tag
  `next`, and any other version `latest`
- The tag and the GitHub Release come after the packages. If publishing fails,
  neither exists yet: re-run the failed jobs. Packages already in the registry
  are skipped
- Set `repository` in each `package.json` to the calling repository, so that
  the package is linked to it and `GITHUB_TOKEN` may publish new versions

## Publishing crates

`publish-crates.yml` publishes the crates of a Cargo workspace to crates.io
during the release. It uses
[Trusted Publishing](https://crates.io/docs/trusted-publishing): crates.io
gives the run a token that lives for 30 minutes, so there is no secret to
store. The workflow builds nothing and does not read the repository's cargo
configuration, so none of your code runs in the job that holds the token.

crates.io refuses a Trusted Publishing token to a run started by
`workflow_run`. The release therefore runs inside the CI run of a push to the
default branch, after CI's own jobs: `ci.yml` calls the repository's
`release.yml`.

```yaml
# .github/workflows/ci.yml
name: CI
on:
  push:
    branches: [main]
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
# Only runs of the same pull request replace each other.
concurrency:
  group: ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
permissions:
  contents: read
jobs:
  test:
    # A draft release PR is not judged until someone marks it ready for review.
    if: ${{ !(github.event_name == 'pull_request' && github.event.pull_request.draft && startsWith(github.head_ref, 'release/')) }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<sha>
      - run: cargo test --workspace   # your checks

  all-green:
    if: always()
    needs: [test]   # every job of CI
    runs-on: ubuntu-latest
    steps:
      - if: contains(needs.*.result, 'failure') || contains(needs.*.result, 'cancelled')
        run: exit 1

  release:
    needs: all-green
    if: >-
      !cancelled() && needs.all-green.result == 'success' &&
      github.event_name == 'push' && github.ref == 'refs/heads/main'
    # Everything the jobs of release.yml need.
    permissions:
      contents: write
      pull-requests: write
      id-token: write
    uses: ./.github/workflows/release.yml
```

```yaml
# .github/workflows/release.yml
name: Release
on:
  workflow_call:
jobs:
  plan:
    permissions:
      contents: read
      pull-requests: read
    uses: x7c1/colophon/.github/workflows/release-plan.yml@<sha>
    with:
      version-scheme: semver

  # Builds the packaged crates, in a job without the token.
  verify:
    needs: plan
    if: needs.plan.outputs.released == 'true'
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@<sha>
        with:
          ref: ${{ needs.plan.outputs.sha }}
          persist-credentials: false
      - run: cargo publish --dry-run --workspace

  crates:
    needs: [plan, verify]
    permissions:
      contents: read
      id-token: write
    uses: x7c1/colophon/.github/workflows/publish-crates.yml@<sha>
    with:
      version: ${{ needs.plan.outputs.version }}
      sha: ${{ needs.plan.outputs.sha }}
      environment: crates-io

  publish:
    needs: [plan, crates]
    permissions:
      contents: write
      pull-requests: write
    uses: x7c1/colophon/.github/workflows/release-publish.yml@<sha>
    with:
      tag: ${{ needs.plan.outputs.tag }}
      sha: ${{ needs.plan.outputs.sha }}
      pr-number: ${{ needs.plan.outputs.pr-number }}
```

- In a push run, `release-plan.yml` cannot see whether CI passed. The `release`
  job guarantees it by needing `all-green`, so `all-green` must need every job
  of CI
- Keep `!cancelled()` in the condition of the `release` job. Without a status
  function, GitHub skips the job whenever any job upstream of `all-green` was
  skipped, such as a check of the pull request title in a push run
- A failed publish turns the CI run red, though `all-green` stays green
- `ci.yml` must not cancel runs in progress on the default branch, because
  that would stop a publish halfway. Do not let those runs share a concurrency
  group either: GitHub drops a waiting run, which may be the release, when a
  newer one arrives
- Every crate that may go to crates.io must carry the version being released.
  Write it with the `command` writer, along with the versions the crates
  require of each other. Members with `publish = false`, or with only other
  registries in `publish`, are left out
- The dry run in `verify` needs cargo 1.90 or later. Apart from members with
  `publish = false`, cargo expects every member to have the same `publish`
  field. If yours differ, add `--registry crates-io`, and `--exclude <crate>`
  for each member that goes only to other registries
- The tag and the GitHub Release come after the crates. If publishing fails,
  neither exists yet: re-run the failed jobs. Crates already on crates.io are
  skipped

Before the first release:

1. Publish the first version of each crate by hand. Trusted Publishing cannot
   create a crate, and the workflow publishes nothing while one is missing.
2. Create the environment (`crates-io` in the example) under Settings ›
   Environments, and limit its deployment branches to the default branch.
   crates.io does not check the branch, so this is what stops another branch
   from publishing. Do not leave it to the first release: GitHub creates a
   missing environment without any protection.
3. On crates.io, add a Trusted Publisher to every crate, with the repository,
   the environment, and the workflow file that starts the run: `ci.yml`, not
   `release.yml` and not colophon's `publish-crates.yml`.

## Repository settings

- Allow squash merge; the default commit title (the PR title) is how the
  release PR workflow recognizes a release landing and skips it
- Draft PRs need a public repository, or a private one on a GitHub plan that
  supports them; the release PR always opens as a draft
- Under Settings › Actions › General, allow GitHub Actions to create pull
  requests when the release PR is opened with `GITHUB_TOKEN`
- Make the `validate` job of the validate workflow a required check, and
  trigger it and CI on `ready_for_review` as in the examples above

## Tokens

By default the release PR is opened with `GITHUB_TOKEN`. GitHub does not start
other workflows for events caused by that token, so CI and the validate check
do not run on the refreshes of the release PR. They run when a person marks
the PR ready for review: that event is caused by the person, not the token, so
the decision to release is also what starts the checks.

To have workflows start on every refresh too, open the release PR as a GitHub
App. The workflow turns the App's private key into a token for the calling
repository only, valid for an hour, so there is no long-lived token to rotate.

1. Create a GitHub App on the account that owns the repositories (Settings ›
   Developer settings › GitHub Apps › New GitHub App):
   - Webhook: inactive
   - Repository permissions: Contents — Read and write, Pull requests — Read
     and write (Metadata — Read-only is added automatically)
   - Where can this GitHub App be installed: Only on this account
2. Note the App's Client ID and generate a private key.
3. Install the App on the repositories that release with colophon (Only
   select repositories).
4. In each repository, add the Client ID as the Actions variable
   `RELEASE_APP_CLIENT_ID` and the private key as the Actions secret
   `RELEASE_APP_PRIVATE_KEY`.
5. Pass them to the release PR workflow:

```yaml
    uses: x7c1/colophon/.github/workflows/release-pr.yml@<sha>
    with:
      version-scheme: semver
      app-client-id: ${{ vars.RELEASE_APP_CLIENT_ID }}
    secrets:
      app-private-key: ${{ secrets.RELEASE_APP_PRIVATE_KEY }}
```

A personal access token with contents and pull-requests write access works
too, passed as the `token` secret, but it has to be replaced when it expires.
