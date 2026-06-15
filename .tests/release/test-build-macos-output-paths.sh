#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd -P)

# shellcheck source=tools/release/common.sh
. "$ROOT_DIR/tools/release/common.sh"

TMPDIR_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/applegate/test-scratch/output-paths"
cleanup() {
  rm -rf "$TMPDIR_ROOT"
}
trap cleanup EXIT HUP INT TERM
rm -rf "$TMPDIR_ROOT"
mkdir -p "$TMPDIR_ROOT"

XDG_STATE_HOME="$TMPDIR_ROOT/state"
HOME="/Users/andersaamodt"
export XDG_STATE_HOME HOME

expected_dist="$XDG_STATE_HOME/applegate/dist"
expected_scratch="$XDG_STATE_HOME/applegate/build/swiftpm"
expected_generated="$XDG_STATE_HOME/applegate/generated"
expected_package="$expected_generated/macos"

[ "$(applegate_packaging_dist_dir)" = "$expected_dist" ] || {
  printf '%s\n' "expected dist dir $expected_dist" >&2
  exit 1
}

[ "$(applegate_packaging_scratch_dir)" = "$expected_scratch" ] || {
  printf '%s\n' "expected scratch dir $expected_scratch" >&2
  exit 1
}

[ "$(applegate_generated_root)" = "$expected_generated" ] || {
  printf '%s\n' "expected generated dir $expected_generated" >&2
  exit 1
}

[ "$(applegate_native_macos_package_dir)" = "$expected_package" ] || {
  printf '%s\n' "expected package dir $expected_package" >&2
  exit 1
}

grep -F 'out_dir=${1-$(applegate_packaging_dist_dir)}' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null
grep -F 'scratch_path=$(applegate_packaging_scratch_dir)' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null
grep -F 'package_dir=$(applegate_native_macos_package_dir)' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null
grep -F 'applegate_ensure_macos_bundle_signature "$app_root"' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null
grep -F 'generated_root=$(applegate_generated_root)' "$ROOT_DIR/scripts/render-native-desktop.sh" >/dev/null

if grep -F '$ROOT_DIR/dist' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null ||
   grep -F '$ROOT_DIR/generated/macos/.build-local' "$ROOT_DIR/tools/release/build-macos-app.sh" >/dev/null; then
  printf '%s\n' 'repo-local macOS packaging defaults must not be present' >&2
  exit 1
fi

if grep -F 'legacy_generated_root="$project_dir/generated"' "$ROOT_DIR/scripts/render-native-desktop.sh" >/dev/null &&
   ! grep -F 'generated_root=$(applegate_generated_root)' "$ROOT_DIR/scripts/render-native-desktop.sh" >/dev/null; then
  printf '%s\n' 'repo-local generated native output defaults must not be present' >&2
  exit 1
fi

security_stub="$TMPDIR_ROOT/bin/security"
mkdir -p "$TMPDIR_ROOT/bin"
cat >"$security_stub" <<'SH'
#!/bin/sh
set -eu
case "$*" in
  *'Artificer Local Development Code Signing'*)
    exit 0
    ;;
esac
exit 1
SH
chmod +x "$security_stub"

detected_identity=$(PATH="$TMPDIR_ROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin" applegate_macos_codesign_identity)
[ "$detected_identity" = "Artificer Local Development Code Signing" ] || {
  printf '%s\n' "expected dedicated local signing identity, got $detected_identity" >&2
  exit 1
}

override_identity=$(PATH="$TMPDIR_ROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin" WIZARDRY_CODESIGN_IDENTITY="Manual Identity" applegate_macos_codesign_identity)
[ "$override_identity" = "Manual Identity" ] || {
  printf '%s\n' "expected manual signing identity override, got $override_identity" >&2
  exit 1
}

cat >"$security_stub" <<'SH'
#!/bin/sh
set -eu
exit 1
SH
fallback_identity=$(PATH="$TMPDIR_ROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin" applegate_macos_codesign_identity)
[ "$fallback_identity" = "-" ] || {
  printf '%s\n' "expected ad-hoc signing fallback, got $fallback_identity" >&2
  exit 1
}

printf '%s\n' 'applegate macOS output path checks passed'
