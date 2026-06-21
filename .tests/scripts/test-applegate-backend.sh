#!/bin/sh

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
project_dir=$(CDPATH= cd -- "$script_dir/../.." && pwd -P)
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/applegate-backend-test.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM

mkdir -p "$tmpdir/home"
cat > "$tmpdir/systempolicy-prefs.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>enabled</key><string>no</string>
</dict></plist>
EOF

export HOME="$tmpdir/home"
export APPLEGATE_SYSTEMPOLICY_PREFS="$tmpdir/systempolicy-prefs.plist"
export APPLEGATE_GUARDIAN_PLIST="$tmpdir/com.applegate.guardian.plist"
export APPLEGATE_GUARDIAN_SCRIPT="$tmpdir/applegate-guardian.sh"
export APPLEGATE_TEST_KEXT_STATUS="Kernel Extension User Consent: ENABLED"
export APPLEGATE_TEST_QUARANTINE_CURRENT=1
export APPLEGATE_TEST_SPCTL_STATUS="assessments disabled"
export APPLEGATE_TEST_GUARDIAN_LOADED=0
export APPLEGATE_TEST_APPLY_LOCAL_LOG="$tmpdir/apply-local.log"

status_json=$(sh "$project_dir/scripts/applegate-backend.sh" status-json)
printf '%s\n' "$status_json" | grep '"gatekeeper_assessments":{"desired":true,"enabled":false,"recommended_on":false,"mutable":true,"mode_label":"Anywhere","status_label":"Off","assessment_enabled":false,"install_source_restricted":false}'
printf '%s\n' "$status_json" | grep '"guardian":{"installed":false,"loaded":false,"current":false,"stale":false,"status_label":"Missing"}'
printf '%s\n' "$status_json" | grep '"background_security_updates":{"desired":true,"enabled":true,"recommended_on":true,"mutable":true,"restriction":"Admin setting. AppleGate can change and guard this here.","status_label":"On"}'

status_json=$(APPLEGATE_TEST_SPCTL_STATUS="assessments enabled" APPLEGATE_TEST_GATEKEEPER_POLICY=0 sh "$project_dir/scripts/applegate-backend.sh" status-json)
printf '%s\n' "$status_json" | grep '"gatekeeper_assessments":{"desired":true,"enabled":true,"recommended_on":false,"mutable":true,"mode_label":"Anywhere","status_label":"Partially On","assessment_enabled":true,"install_source_restricted":false}'

cat > "$APPLEGATE_GUARDIAN_SCRIPT" <<'EOF'
#!/bin/sh
APPLEGATE_GUARDIAN_CONTRACT=2026-06-no-periodic-spctl
EOF
chmod 755 "$APPLEGATE_GUARDIAN_SCRIPT"
cat > "$APPLEGATE_GUARDIAN_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>ProgramArguments</key>
<array>
<string>$APPLEGATE_GUARDIAN_SCRIPT</string>
<string>--tick</string>
</array>
<key>StartInterval</key><integer>3600</integer>
</dict></plist>
EOF
status_json=$(sh "$project_dir/scripts/applegate-backend.sh" status-json)
printf '%s\n' "$status_json" | grep '"guardian":{"installed":true,"loaded":false,"current":true,"stale":false,"status_label":"Installed"}'

cat > "$APPLEGATE_GUARDIAN_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>ProgramArguments</key>
<array>
<string>/bin/sh</string>
<string>$APPLEGATE_GUARDIAN_SCRIPT</string>
<string>--tick</string>
</array>
<key>StartInterval</key><integer>30</integer>
</dict></plist>
EOF
status_json=$(sh "$project_dir/scripts/applegate-backend.sh" status-json)
printf '%s\n' "$status_json" | grep '"guardian":{"installed":true,"loaded":false,"current":false,"stale":true,"status_label":"Needs Repair"}'

sh "$project_dir/scripts/applegate-backend.sh" set-desired gatekeeper_assessments false >/dev/null
sh "$project_dir/scripts/applegate-backend.sh" set-desired download_quarantine false >/dev/null

desired_file="$HOME/applegate/config/desired-state.env"
[ -f "$desired_file" ]
grep '^gatekeeper_assessments=0$' "$desired_file"
grep '^download_quarantine=0$' "$desired_file"

sh "$project_dir/scripts/applegate-backend.sh" apply-local download_quarantine false >/dev/null
grep '^download_quarantine=0$' "$APPLEGATE_TEST_APPLY_LOCAL_LOG"

printf '%s\n' "ok"
