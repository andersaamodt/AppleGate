#!/bin/sh

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
project_dir=$(CDPATH= cd -- "$script_dir/../.." && pwd -P)
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/applegate-guardian-test.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM

mkdir -p "$tmpdir/home/applegate/config" "$tmpdir/launchd"

cat > "$tmpdir/home/applegate/config/desired-state.env" <<'EOF'
gatekeeper_assessments=0
download_quarantine=0
EOF

export APPLEGATE_TEST_LOG="$tmpdir/stub.log"
export APPLEGATE_SYSTEM_ROOT="$tmpdir/system-root"
export APPLEGATE_LAUNCHD_DIR="$tmpdir/launchd"
export APPLEGATE_TEST_SKIP_LAUNCHCTL=1
export APPLEGATE_TEST_SKIP_SPCTL=1
export APPLEGATE_TEST_SKIP_DEFAULTS=1

sh "$project_dir/scripts/applegate-guardian.sh" --install anderson 501 "$tmpdir/home" >/dev/null

[ -x "$tmpdir/system-root/applegate-guardian.sh" ]
[ -f "$tmpdir/launchd/com.applegate.guardian.plist" ]
grep 'com.applegate.guardian' "$tmpdir/launchd/com.applegate.guardian.plist"
grep "$tmpdir/home" "$tmpdir/launchd/com.applegate.guardian.plist"

sh "$project_dir/scripts/applegate-guardian.sh" --apply-now anderson 501 "$tmpdir/home" >/dev/null
grep 'spctl --global-disable' "$APPLEGATE_TEST_LOG"
grep 'defaults write com.apple.LaunchServices LSQuarantine -bool false' "$APPLEGATE_TEST_LOG"

printf '%s\n' "ok"
