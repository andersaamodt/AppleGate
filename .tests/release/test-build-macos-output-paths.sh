#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd -P)

# shellcheck source=tools/release/common.sh
. "$ROOT_DIR/tools/release/common.sh"

TMPDIR_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/applegate-output-paths.XXXXXX")
cleanup() {
  rm -rf "$TMPDIR_ROOT"
}
trap cleanup EXIT HUP INT TERM

XDG_STATE_HOME="$TMPDIR_ROOT/state"
HOME="/Users/andersaamodt"
export XDG_STATE_HOME HOME

expected_dist="$XDG_STATE_HOME/applegate/dist"
expected_scratch="$XDG_STATE_HOME/applegate/build/swiftpm"

[ "$(applegate_packaging_dist_dir)" = "$expected_dist" ] || {
  printf '%s\n' "expected dist dir $expected_dist" >&2
  exit 1
}

[ "$(applegate_packaging_scratch_dir)" = "$expected_scratch" ] || {
  printf '%s\n' "expected scratch dir $expected_scratch" >&2
  exit 1
}

grep -F 'out_dir=${1-$(applegate_packaging_dist_dir)}' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null
grep -F 'scratch_path=$(applegate_packaging_scratch_dir)' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null

if grep -F '$ROOT_DIR/dist' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null ||
   grep -F '$ROOT_DIR/generated/macos/.build-local' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null; then
  printf '%s\n' 'repo-local macOS packaging defaults must not be present' >&2
  exit 1
fi

printf '%s\n' 'applegate macOS output path checks passed'
