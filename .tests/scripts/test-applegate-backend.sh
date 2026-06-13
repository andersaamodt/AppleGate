#!/bin/sh

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
project_dir=$(CDPATH= cd -- "$script_dir/../.." && pwd -P)
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/applegate-backend-test.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT HUP INT TERM

mkdir -p "$tmpdir/home"

export HOME="$tmpdir/home"
export APPLEGATE_TEST_SPCTL_STATUS="assessments enabled"
export APPLEGATE_TEST_KEXT_STATUS="Kernel Extension User Consent: ENABLED"
export APPLEGATE_TEST_QUARANTINE_CURRENT=1
export APPLEGATE_TEST_GUARDIAN_INSTALLED=0
export APPLEGATE_TEST_GUARDIAN_LOADED=0
export APPLEGATE_TEST_APPLY_LOCAL_LOG="$tmpdir/apply-local.log"

status_json=$(sh "$project_dir/scripts/applegate-backend.sh" status-json)
printf '%s\n' "$status_json" | grep '"gatekeeper_assessments":{"desired":true,"enabled":true'
printf '%s\n' "$status_json" | grep '"guardian":{"installed":false,"loaded":false}'

sh "$project_dir/scripts/applegate-backend.sh" set-desired gatekeeper_assessments false >/dev/null
sh "$project_dir/scripts/applegate-backend.sh" set-desired download_quarantine false >/dev/null

desired_file="$HOME/applegate/config/desired-state.env"
[ -f "$desired_file" ]
grep '^gatekeeper_assessments=0$' "$desired_file"
grep '^download_quarantine=0$' "$desired_file"

sh "$project_dir/scripts/applegate-backend.sh" apply-local download_quarantine false >/dev/null
grep '^download_quarantine=0$' "$APPLEGATE_TEST_APPLY_LOCAL_LOG"

printf '%s\n' "ok"
