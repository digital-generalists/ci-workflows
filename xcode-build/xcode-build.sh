#!/usr/bin/env bash
# One unsigned build of one Xcode scheme.
#
# KIND         project or workspace
# PROJ         path of the .xcodeproj or .xcworkspace in the repo
# SCHEME       scheme name, may contain spaces
# DEST         xcodebuild destination
# RUNNER_TEMP  where derived data goes
#
# Each project gets its own derived-data folder, shared by its schemes. With one
# folder for all, a framework built by one project can shadow the copy another
# project links, and the dependent build fails.
#
# Exit status: 2 for input that cannot be used, otherwise that of xcodebuild.
set -euo pipefail

refuse() {
  echo "::error::xcode-build: $1"
  exit 2
}

case "${KIND:-}" in
  project|workspace) ;;
  *) refuse "kind must be project or workspace" ;;
esac
[ -n "${SCHEME:-}" ] || refuse "scheme is empty"
[ -n "${DEST:-}" ] || refuse "destination is empty"
# Both kinds are folders on disk.
[ -n "${PROJ:-}" ] && [ -d "$PROJ" ] || refuse "path does not exist in the repo"

# The file name keeps the folder readable. The checksum of the whole path keeps
# two projects with the same file name apart.
sum="$(printf '%s' "$PROJ" | cksum)"
derived="${RUNNER_TEMP:?}/derived-data/$(basename -- "$PROJ")-${sum%% *}"

# exec, and no pipe: the step ends with the status of xcodebuild itself.
exec xcodebuild "-$KIND" "$PROJ" -scheme "$SCHEME" -destination "$DEST" \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build
