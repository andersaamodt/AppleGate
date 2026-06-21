#!/bin/sh

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
project_dir=$(CDPATH= cd -- "$script_dir/../.." && pwd -P)
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/applegate-guardian-test.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM

mkdir -p "$tmpdir/home/applegate/config" "$tmpdir/launchd"
cat > "$tmpdir/systempolicy-prefs.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>enabled</key><string>yes</string>
</dict></plist>
EOF

cat > "$tmpdir/home/applegate/config/desired-state.env" <<'EOF'
gatekeeper_assessments=0
download_quarantine=0
EOF

export APPLEGATE_TEST_LOG="$tmpdir/stub.log"
export APPLEGATE_SYSTEM_ROOT="$tmpdir/system-root"
export APPLEGATE_LAUNCHD_DIR="$tmpdir/launchd"
export APPLEGATE_SYSTEMPOLICY_PREFS="$tmpdir/systempolicy-prefs.plist"
export APPLEGATE_TEST_SKIP_LAUNCHCTL=1
export APPLEGATE_TEST_SKIP_SPCTL=1
export APPLEGATE_TEST_SKIP_DEFAULTS=1
export APPLEGATE_TEST_SPCTL_STATUS="assessments disabled"

sh "$project_dir/scripts/applegate-guardian.sh" --install anderson 501 "$tmpdir/home" >/dev/null

[ -x "$tmpdir/system-root/applegate-guardian.sh" ]
[ -f "$tmpdir/launchd/com.applegate.guardian.plist" ]
grep 'com.applegate.guardian' "$tmpdir/launchd/com.applegate.guardian.plist"
grep "$tmpdir/home" "$tmpdir/launchd/com.applegate.guardian.plist"
grep '<string>--tick</string>' "$tmpdir/launchd/com.applegate.guardian.plist"
grep '<integer>3600</integer>' "$tmpdir/launchd/com.applegate.guardian.plist"
if grep '<string>/bin/sh</string>' "$tmpdir/launchd/com.applegate.guardian.plist"; then
  printf '%s\n' 'guardian launch daemon should run the installed guardian script directly' >&2
  exit 1
fi

sh "$project_dir/scripts/applegate-guardian.sh" --apply-now anderson 501 "$tmpdir/home" >/dev/null
grep 'spctl --global-disable' "$APPLEGATE_TEST_LOG"
grep 'systempolicy enabled=no' "$APPLEGATE_TEST_LOG"
grep 'defaults write com.apple.LaunchServices LSQuarantine -bool false' "$APPLEGATE_TEST_LOG"
plutil -extract enabled raw -o - "$APPLEGATE_SYSTEMPOLICY_PREFS" | grep '^no$'

: > "$APPLEGATE_TEST_LOG"
sh "$project_dir/scripts/applegate-guardian.sh" --apply-now anderson 501 "$tmpdir/home" >/dev/null
if grep 'spctl --global-disable' "$APPLEGATE_TEST_LOG"; then
  printf '%s\n' 'guardian reapplied gatekeeper despite matching desired state' >&2
  exit 1
fi

cat > "$tmpdir/spctl-fail" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$tmpdir/spctl-fail"
plutil -replace enabled -string yes "$APPLEGATE_SYSTEMPOLICY_PREFS"
: > "$APPLEGATE_TEST_LOG"
APPLEGATE_TEST_SKIP_SPCTL=0 \
APPLEGATE_SPCTL="$tmpdir/spctl-fail" \
APPLEGATE_TEST_SKIP_SYSTEMPOLICY_PREFS=1 \
APPLEGATE_GATEKEEPER_BACKOFF_SECONDS=600 \
  sh "$project_dir/scripts/applegate-guardian.sh" --tick anderson 501 "$tmpdir/home" >/dev/null
if grep 'spctl --global-disable' "$APPLEGATE_TEST_LOG"; then
  printf '%s\n' 'guardian periodic tick must not call spctl' >&2
  exit 1
fi
grep 'skipped gatekeeper apply during periodic tick' "$APPLEGATE_SYSTEM_ROOT/guardian.log"

: > "$APPLEGATE_TEST_LOG"
APPLEGATE_TEST_SKIP_SPCTL=0 \
APPLEGATE_SPCTL="$tmpdir/spctl-fail" \
APPLEGATE_TEST_SKIP_SYSTEMPOLICY_PREFS=1 \
APPLEGATE_GATEKEEPER_BACKOFF_SECONDS=600 \
  sh "$project_dir/scripts/applegate-guardian.sh" --apply-now anderson 501 "$tmpdir/home" >/dev/null
disable_count=$(grep -c 'spctl --global-disable' "$APPLEGATE_TEST_LOG" || true)
[ "$disable_count" = 1 ] || {
  printf '%s\n' "guardian explicit apply did not attempt gatekeeper change once; count=$disable_count" >&2
  exit 1
}

plutil -replace enabled -string no "$APPLEGATE_SYSTEMPOLICY_PREFS"
: > "$APPLEGATE_TEST_LOG"
APPLEGATE_TEST_SPCTL_STATUS="assessments enabled" \
APPLEGATE_TEST_SKIP_SPCTL=1 \
  sh "$project_dir/scripts/applegate-guardian.sh" --apply-now anderson 501 "$tmpdir/home" >/dev/null
grep 'spctl --global-disable' "$APPLEGATE_TEST_LOG"

plutil -replace enabled -string yes "$APPLEGATE_SYSTEMPOLICY_PREFS"
: > "$APPLEGATE_TEST_LOG"
export APPLEGATE_TEST_OPEN_LOG="$tmpdir/open-profile.log"
APPLEGATE_TEST_SPCTL_STATUS="assessments enabled" \
APPLEGATE_TEST_SKIP_SPCTL=1 \
  sh "$project_dir/scripts/applegate-guardian.sh" --apply-now anderson 501 "$tmpdir/home" >/dev/null
grep "$tmpdir/home/applegate/profiles/AppleGate-Gatekeeper.mobileconfig" "$tmpdir/open-profile.log"
plutil -extract PayloadContent.0.EnableAssessment raw -o - "$tmpdir/home/applegate/profiles/AppleGate-Gatekeeper.mobileconfig" | grep '^false$'
plutil -extract PayloadContent.0.AllowIdentifiedDevelopers raw -o - "$tmpdir/home/applegate/profiles/AppleGate-Gatekeeper.mobileconfig" | grep '^true$'
unset APPLEGATE_TEST_OPEN_LOG

plutil -replace enabled -string no "$APPLEGATE_SYSTEMPOLICY_PREFS"
: > "$APPLEGATE_TEST_LOG"
APPLEGATE_TEST_SPCTL_STATUS="assessments enabled"
sh "$project_dir/scripts/applegate-guardian.sh" --apply-one gatekeeper_assessments true anderson 501 "$tmpdir/home" >/dev/null
grep 'spctl --global-enable' "$APPLEGATE_TEST_LOG"
grep 'systempolicy enabled=yes' "$APPLEGATE_TEST_LOG"
grep '^gatekeeper_assessments=0$' "$tmpdir/home/applegate/config/desired-state.env"
plutil -extract enabled raw -o - "$APPLEGATE_SYSTEMPOLICY_PREFS" | grep '^yes$'

printf '%s\n' "ok"
