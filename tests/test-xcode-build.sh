#!/usr/bin/env bash
# Runs xcode-build/xcode-build.sh with a stand-in xcodebuild that records how it
# was called. Nothing is built, so this runs on Linux too.
# Written for bash 3.2 and later. TEST_FORMAT=tap prints TAP instead of marks.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${REPO_ROOT}/xcode-build/xcode-build.sh"
ACTION="${REPO_ROOT}/xcode-build/action.yml"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

SIMULATOR='generic/platform=iOS Simulator'

mkdir -p "${TMP}/bin" "${TMP}/runner" "${TMP}/repo/App.xcodeproj" \
  "${TMP}/repo/Other.xcodeproj" "${TMP}/repo/nested/App.xcodeproj" \
  "${TMP}/repo/My Apps/All.xcworkspace"
: >"${TMP}/repo/File.xcodeproj"

# Each call adds a line to "calls" and writes its arguments, one per line.
cat >"${TMP}/bin/xcodebuild" <<'FAKE'
#!/usr/bin/env bash
echo call >>"${FAKE_DIR}/calls"
printf '%s\n' "$@" >"${FAKE_DIR}/args"
exit "${FAKE_STATUS:-0}"
FAKE
chmod +x "${TMP}/bin/xcodebuild"

failures=0
count=0
status=0
[ "${TEST_FORMAT:-}" = tap ] && echo "TAP version 13"

assert() {
  local description="$1"
  shift
  count=$((count + 1))
  if "$@"; then
    if [ "${TEST_FORMAT:-}" = tap ]; then echo "ok ${count} - ${description}"
    else echo "  ✓ ${description}"; fi
  else
    failures=$((failures + 1))
    if [ "${TEST_FORMAT:-}" = tap ]; then echo "not ok ${count} - ${description}"
    else echo "  ✗ ${description}" >&2; fi
  fi
}

finish() {
  [ "${TEST_FORMAT:-}" = tap ] && echo "1..${count}"
  if [ "${failures}" -gt 0 ]; then
    echo "${failures} assertion(s) failed" >&2
    exit 1
  fi
  [ "${TEST_FORMAT:-}" = tap ] || echo "All assertions passed."
}

# run_build KIND PATH SCHEME [DESTINATION]
run_build() {
  rm -f "${TMP}/calls" "${TMP}/args"
  status=0
  (cd "${TMP}/repo" &&
    PATH="${TMP}/bin:${PATH}" FAKE_DIR="${TMP}" RUNNER_TEMP="${TMP}/runner" \
      KIND="$1" PROJ="$2" SCHEME="$3" DEST="${4-${SIMULATOR}}" \
      bash "${BUILD}") >"${TMP}/log" 2>&1 || status=$?
}

calls() {
  if [ -f "${TMP}/calls" ]; then grep -c . "${TMP}/calls"; else echo 0; fi
}

# arg N: the Nth argument of the last call.
arg() {
  [ -f "${TMP}/args" ] && sed -n "$1p" "${TMP}/args"
}

derived_data() {
  [ -f "${TMP}/args" ] && sed -n '/^-derivedDataPath$/{n;p;}' "${TMP}/args"
}

# called_with ARG...: exactly these arguments, in this order.
called_with() {
  [ -f "${TMP}/args" ] && [ "$(cat "${TMP}/args")" = "$(printf '%s\n' "$@")" ]
}

# refused DESCRIPTION KIND PATH SCHEME [DESTINATION]
refused() {
  local description="$1"
  shift
  run_build "$@"
  assert "${description}: status 2 and no xcodebuild" \
    test "${status}/$(calls)" = "2/0"
}

[ "${TEST_FORMAT:-}" = tap ] || echo "xcode-build.sh"

run_build project App.xcodeproj App
assert "a valid call runs xcodebuild once" test "${status}/$(calls)" = "0/1"
data="$(derived_data)"
assert "with the kind, path, scheme, destination, no signing and build" \
  called_with -project App.xcodeproj -scheme App -destination "${SIMULATOR}" \
  -derivedDataPath "${data:-missing}" CODE_SIGNING_ALLOWED=NO build
assert "derived data is under RUNNER_TEMP" \
  test "${data#"${TMP}/runner/derived-data/"}" != "${data}"

run_build workspace "My Apps/All.xcworkspace" "Public Release" "platform=macOS"
assert "a workspace is passed with -workspace" test "$(arg 1)" = "-workspace"
assert "a path with a space is one argument" test "$(arg 2)" = "My Apps/All.xcworkspace"
assert "a scheme with a space is one argument" test "$(arg 4)" = "Public Release"
assert "the given destination is passed on" test "$(arg 6)" = "platform=macOS"

# shellcheck disable=SC2016
run_build project App.xcodeproj '$(touch pwned) ; x'
# shellcheck disable=SC2016
assert "shell characters in a scheme stay text" test "$(arg 4)" = '$(touch pwned) ; x'
assert "and nothing in it is run" test ! -e "${TMP}/repo/pwned"

run_build project App.xcodeproj One
first="$(derived_data)"
run_build project App.xcodeproj Two
second="$(derived_data)"
run_build project Other.xcodeproj One
other="$(derived_data)"
run_build project nested/App.xcodeproj One
nested="$(derived_data)"
assert "two schemes of one project share a derived-data folder" \
  test -n "${first}" -a "${first}" = "${second}"
assert "two projects get two derived-data folders" \
  test -n "${other}" -a "${first}" != "${other}"
assert "two projects with the same file name get two folders" \
  test -n "${nested}" -a "${first}" != "${nested}"

refused "another kind" package App.xcodeproj App
refused "an empty kind" "" App.xcodeproj App
refused "an empty scheme" project App.xcodeproj ""
refused "a path that does not exist" project Missing.xcodeproj App
refused "an empty path" project "" App
refused "a path that is a file" project File.xcodeproj App
refused "an empty destination" project App.xcodeproj App ""

FAKE_STATUS=65
export FAKE_STATUS
run_build project App.xcodeproj App
unset FAKE_STATUS
assert "ends with the status of xcodebuild" test "${status}/$(calls)" = "65/1"

[ "${TEST_FORMAT:-}" = tap ] || echo "action test"

DEVICE='platform=iOS Simulator,name=Some Phone,OS=1.0'

# This stand-in also keeps what the step output held when xcodebuild started.
cat >"${TMP}/bin/xcodebuild" <<'FAKE'
#!/usr/bin/env bash
echo call >>"${FAKE_DIR}/calls"
printf '%s\n' "$@" >"${FAKE_DIR}/args"
cp "${GITHUB_OUTPUT:-/dev/null}" "${FAKE_DIR}/output-at-start" 2>/dev/null || true
exit "${FAKE_STATUS:-0}"
FAKE

# run_action ACTION [DESTINATION]
run_action() {
  rm -f "${TMP}/calls" "${TMP}/args" "${TMP}/output-at-start"
  : >"${TMP}/output"
  status=0
  (cd "${TMP}/repo" &&
    PATH="${TMP}/bin:${PATH}" FAKE_DIR="${TMP}" RUNNER_TEMP="${TMP}/runner" \
      GITHUB_OUTPUT="${TMP}/output" XCODE_ACTION="$1" \
      KIND=project PROJ=App.xcodeproj SCHEME=App DEST="${2-${DEVICE}}" \
      bash "${BUILD}") >"${TMP}/log" 2>&1 || status=$?
}

result_bundle() {
  sed -n 's/^result-bundle=//p' "${TMP}/output"
}

bundle_argument() {
  [ -f "${TMP}/args" ] && sed -n '/^-resultBundlePath$/{n;p;}' "${TMP}/args"
}

run_action test
assert "a test runs xcodebuild once" test "${status}/$(calls)" = "0/1"
data="$(derived_data)"
bundle="$(bundle_argument)"
assert "with coverage, a result bundle, no signing and test" \
  called_with -project App.xcodeproj -scheme App -destination "${DEVICE}" \
  -derivedDataPath "${data:-missing}" -enableCodeCoverage YES \
  -resultBundlePath "${bundle:-missing}" CODE_SIGNING_ALLOWED=NO test
assert "the result bundle is under RUNNER_TEMP/test-results" \
  test "${bundle#"${TMP}/runner/test-results/"}" != "${bundle}"
assert "the result bundle is an .xcresult" test "${bundle%.xcresult}" != "${bundle}"
assert "xcodebuild is left to create the bundle, in a folder that exists" \
  test -n "${bundle}" -a ! -e "${bundle}" -a -d "${bundle%/*}"
assert "the output result-bundle names it" \
  test -n "${bundle}" -a "$(result_bundle)" = "${bundle}"
assert "the output is written before xcodebuild starts" \
  grep -q -x -F "result-bundle=${bundle:-missing}" "${TMP}/output-at-start"

run_action test
assert "a second test run gets another result bundle" \
  test -n "$(bundle_argument)" -a "$(bundle_argument)" != "${bundle}"

FAKE_STATUS=65
export FAKE_STATUS
run_action test
unset FAKE_STATUS
assert "a failed test run ends with the status of xcodebuild" \
  test "${status}/$(calls)" = "65/1"
assert "and still names its result bundle" \
  test -n "$(result_bundle)" -a "$(result_bundle)" = "$(bundle_argument)"

run_action build "${SIMULATOR}"
data="$(derived_data)"
assert "action build gives the same arguments as no action" \
  called_with -project App.xcodeproj -scheme App -destination "${SIMULATOR}" \
  -derivedDataPath "${data:-missing}" CODE_SIGNING_ALLOWED=NO build
assert "a build writes no output" test ! -s "${TMP}/output"

# refused_action DESCRIPTION ACTION [DESTINATION]
refused_action() {
  local description="$1"
  shift
  run_action "$@"
  assert "${description}: status 2, no xcodebuild and no output" \
    test "${status}/$(calls)/$(result_bundle)" = "2/0/"
}

refused_action "a test on a generic destination" test "${SIMULATOR}"
refused_action "another action" archive
refused_action "an empty action" ""

[ "${TEST_FORMAT:-}" = tap ] || echo "action.yml"
for input in kind path scheme destination; do
  assert "declares the input ${input}" grep -q "^  ${input}:$" "${ACTION}"
done
assert "the destination defaults to the iOS simulator" \
  grep -q -F "default: ${SIMULATOR}" "${ACTION}"
assert "runs the script from the action folder" \
  grep -q -F 'run: bash "$GITHUB_ACTION_PATH/xcode-build.sh"' "${ACTION}"
assert "declares the input action" grep -q "^  action:$" "${ACTION}"
assert "the action defaults to build" grep -q "^    default: build$" "${ACTION}"
# shellcheck disable=SC2016
assert "passes the action to the script" \
  grep -q -F 'XCODE_ACTION: ${{ inputs.action }}' "${ACTION}"
# shellcheck disable=SC2016
assert "gives the result bundle of the script as an output" \
  grep -q -F 'value: ${{ steps.xcodebuild.outputs.result-bundle }}' "${ACTION}"
assert "the script step has the id that the output reads" \
  grep -q -x -e "    - id: xcodebuild" "${ACTION}"

finish
