#!/usr/bin/env bash
# One unsigned build, or one unsigned test run, of one Xcode scheme.
#
# XCODE_ACTION  build (when unset) or test
# KIND          project or workspace
# PROJ          path of the .xcodeproj or .xcworkspace in the repo
# SCHEME        scheme name, may contain spaces
# DEST          xcodebuild destination; a test needs a real one, not generic/...
# RUNNER_TEMP   where derived data and test results go
#
# Each project gets its own derived-data folder, shared by its schemes. With one
# folder for all, a framework built by one project can shadow the copy another
# project links, and the dependent build fails.
#
# A test run collects coverage, writes a result bundle and names it in the step
# output result-bundle.
#
# Exit status: 2 for input that cannot be used, otherwise that of xcodebuild.
set -euo pipefail

refuse() {
  echo "::error::xcode-build: $1"
  exit 2
}

action="${XCODE_ACTION-build}"
case "$action" in
  build|test) ;;
  *) refuse "action must be build or test" ;;
esac
case "${KIND:-}" in
  project|workspace) ;;
  *) refuse "kind must be project or workspace" ;;
esac
[ -n "${SCHEME:-}" ] || refuse "scheme is empty"
[ -n "${DEST:-}" ] || refuse "destination is empty"
if [ "$action" = test ]; then
  case "$DEST" in
    generic/*) refuse "tests need a real simulator or device as destination" ;;
  esac
fi
# Both kinds are folders on disk.
[ -n "${PROJ:-}" ] && [ -d "$PROJ" ] || refuse "path does not exist in the repo"

# The file name keeps the folder readable. The checksum of the whole path keeps
# two projects with the same file name apart.
sum="$(printf '%s' "$PROJ" | cksum)"
derived="${RUNNER_TEMP:?}/derived-data/$(basename -- "$PROJ")-${sum%% *}"

args=("-$KIND" "$PROJ" -scheme "$SCHEME" -destination "$DEST" -derivedDataPath "$derived")

if [ "$action" = test ]; then
  # xcodebuild refuses a result bundle that exists, so each run gets a folder of
  # its own. The output is written now, so that a failed run can be counted too.
  mkdir -p "${RUNNER_TEMP}/test-results"
  results="$(mktemp -d "${RUNNER_TEMP}/test-results/run.XXXXXX")"
  bundle="${results}/tests.xcresult"
  [ -z "${GITHUB_OUTPUT:-}" ] || echo "result-bundle=${bundle}" >>"$GITHUB_OUTPUT"
  args+=(-enableCodeCoverage YES -resultBundlePath "$bundle")
fi

# exec, and no pipe: the step ends with the status of xcodebuild itself.
exec xcodebuild "${args[@]}" CODE_SIGNING_ALLOWED=NO "$action"
