# ci-workflows

Shared GitHub Actions building blocks. Three composite actions:

| Action | What it does |
|---|---|
| `gate` | Turns every job that `ci-ok` needs into one pass or fail |
| `changes` | Says whether a costly build is needed for the files that changed |
| `xcode-build` | Builds one Xcode scheme without signing |

## Referencing these actions

Use the `v1` tag:

```yaml
uses: digital-generalists/ci-workflows/gate@v1
```

The tag is for these actions only. Third-party actions stay pinned to a full
commit hash, with the version in a comment.

`v1` moves only after this repository's own `ci-ok` check passes, one caller has
passed with the new commit, and the owner approves. Until a change has been
through that, try it by referencing its full commit hash.

## gate

Each workflow ends in one job named `ci-ok`. It is the only check a branch rule
needs to require.

| Input | Required | Meaning |
|---|---|---|
| `needs` | yes | `${{ toJSON(needs) }}` |
| `allowed-skips` | no, default empty | Space-separated `job:output` pairs, where `output` is an output of the job named `changes` |

```yaml
  ci-ok:
    needs: [build, unit]
    if: always()
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    permissions: {}
    steps:
      - uses: digital-generalists/ci-workflows/gate@v1
        with:
          needs: ${{ toJSON(needs) }}
```

Two rules the action cannot check for you:

- `needs` must name **every other job** in the workflow. A job left out is not
  gated.
- `ci-ok` must carry `if: always()`. Without it, a failed job makes `ci-ok`
  skip, and GitHub treats a skipped required check as passed.

The gate passes only when every needed job succeeded. A skipped job counts only
when the `changes` job explains it: the job is listed in `allowed-skips`,
`changes` succeeded, and the named output is exactly `false`. A failed or
cancelled job, any other skip, and an unreadable `needs` value all fail. Do not
use `continue-on-error`, which reports a failed job as successful.

## changes

| Input | Required | Meaning |
|---|---|---|
| `skip-regex` | yes | Extended regular expression, on one line. Build unless every changed file path matches it |

| Output | Meaning |
|---|---|
| `build` | `true` or `false` |

The job must check out with `fetch-depth: 0` and, on pull requests, keep the
default checkout (the merge commit). The action answers `true` whenever it
cannot be sure: tag pushes, manual runs, a new branch, a missing base commit,
no changed files, and a pattern that is empty, invalid or matches everything.
Renames count on both sides, so moving a source file into a skipped path still
builds.

```yaml
  changes:
    runs-on: ubuntu-24.04
    timeout-minutes: 5
    permissions:
      contents: read
    outputs:
      build: ${{ steps.changes.outputs.build }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
          persist-credentials: false
      - id: changes
        uses: digital-generalists/ci-workflows/changes@v1
        with:
          skip-regex: '(\.md$|^\.gitignore$)'

  app:
    needs: [changes]
    if: needs.changes.outputs.build == 'true'
    # ...

  ci-ok:
    needs: [changes, app]
    if: always()
    # ...
    steps:
      - uses: digital-generalists/ci-workflows/gate@v1
        with:
          needs: ${{ toJSON(needs) }}
          allowed-skips: app:build
```

Do not use a workflow-level `paths` filter for this. It stops the workflow from
starting, so the required check never appears.

A job that needs a skipped job is skipped too, so list it in `allowed-skips` as
well.

## xcode-build

Builds one scheme with `CODE_SIGNING_ALLOWED=NO`, so it needs no certificate or
profile. It runs no tests. Use it on a macOS runner, after a checkout.

| Input | Required | Meaning |
|---|---|---|
| `kind` | yes | `project` or `workspace` |
| `path` | yes | Path of the `.xcodeproj` or `.xcworkspace` in the repository |
| `scheme` | yes | Scheme name. It may contain spaces |
| `destination` | no, default `generic/platform=iOS Simulator` | `xcodebuild` destination |

```yaml
  xcode:
    runs-on: xcode-27
    timeout-minutes: 30
    permissions:
      contents: read
    env:
      DEVELOPER_DIR: /Applications/Xcode_27.2.app/Contents/Developer
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: digital-generalists/ci-workflows/xcode-build@v1
        with:
          kind: project
          path: App/App.xcodeproj
          scheme: App
```

Build several schemes as several steps of one job, which saves repeating the
runner setup.

**Every project gets its own derived-data folder.** The schemes of one project
share it, and no two projects do. With a shared folder, a framework built by one
project can shadow the copy another project links, and the dependent project
then fails to build although nothing is wrong with it.

The step fails when `xcodebuild` fails. It ends with status 2, without building,
when `kind` is something else, when `path` is not a folder in the repository, or
when `scheme` or `destination` is empty.

## Working on this repository

```bash
for t in tests/test-*.sh; do bash "$t" || break; done
```

The workflow also runs `changes`, `gate`, `actionlint` and `zizmor`. Its own
`ci-ok` does not use `./gate`, so that a broken gate cannot approve itself.
`xcode-build` is tested with a stand-in for `xcodebuild`; a real build is proven
by a caller before the tag moves.
