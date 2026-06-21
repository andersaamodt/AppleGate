#!/bin/sh

case "${1-}" in
--help|--usage|-h)
  cat <<'USAGE'
Usage: applegate-guardian.sh ACTION USER UID HOME

Actions:
  --install USER UID HOME
  --install-and-apply USER UID HOME
  --apply-now USER UID HOME
  --install-and-apply-one KEY ENABLED USER UID HOME
  --apply-one KEY ENABLED USER UID HOME
  --tick USER UID HOME
USAGE
  exit 0
  ;;
esac

set -eu

APPLEGATE_GUARDIAN_CONTRACT=2026-06-no-periodic-spctl

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

system_root=${APPLEGATE_SYSTEM_ROOT:-"/Library/Application Support/AppleGate"}
launchd_dir=${APPLEGATE_LAUNCHD_DIR:-/Library/LaunchDaemons}
spctl_cmd=${APPLEGATE_SPCTL:-/usr/sbin/spctl}
defaults_cmd=${APPLEGATE_DEFAULTS:-/usr/bin/defaults}
launchctl_cmd=${APPLEGATE_LAUNCHCTL:-/bin/launchctl}
sudo_cmd=${APPLEGATE_SUDO:-/usr/bin/sudo}
open_cmd=${APPLEGATE_OPEN:-/usr/bin/open}
plutil_cmd=${APPLEGATE_PLUTIL:-/usr/bin/plutil}
plistbuddy_cmd=${APPLEGATE_PLISTBUDDY:-/usr/libexec/PlistBuddy}
guardian_label=com.applegate.guardian
installed_script="$system_root/applegate-guardian.sh"
plist_path="$launchd_dir/$guardian_label.plist"
log_path="$system_root/guardian.log"
backoff_dir="$system_root/backoff"
systempolicy_prefs=${APPLEGATE_SYSTEMPOLICY_PREFS:-/var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist}
softwareupdate_domain=${APPLEGATE_SOFTWAREUPDATE_DOMAIN:-/Library/Preferences/com.apple.SoftwareUpdate}
gatekeeper_backoff_seconds=${APPLEGATE_GATEKEEPER_BACKOFF_SECONDS:-600}
gatekeeper_profile_identifier=com.applegate.gatekeeper
gatekeeper_payload_identifier=com.applegate.gatekeeper.systempolicy

timestamp() {
  date '+%Y-%m-%d %H:%M:%S'
}

log_line() {
  mkdir -p "$system_root"
  printf '%s %s\n' "$(timestamp)" "$1" >> "$log_path"
}

epoch_seconds() {
  date '+%s'
}

backoff_path() {
  key=$1
  mkdir -p "$backoff_dir"
  printf '%s\n' "$backoff_dir/$key.last-failure"
}

backoff_active() {
  key=$1
  seconds=$2
  path=$(backoff_path "$key")
  [ -f "$path" ] || return 1
  last=$(cat "$path" 2>/dev/null || printf '')
  case $last in ''|*[!0-9]*) return 1 ;; esac
  now=$(epoch_seconds)
  [ $((now - last)) -lt "$seconds" ]
}

record_backoff_failure() {
  key=$1
  path=$(backoff_path "$key")
  printf '%s\n' "$(epoch_seconds)" > "$path"
}

clear_backoff_failure() {
  key=$1
  path=$(backoff_path "$key")
  rm -f "$path" >/dev/null 2>&1 || true
}

record_test_command() {
  if [ -n "${APPLEGATE_TEST_LOG:-}" ]; then
    printf '%s\n' "$*" >> "$APPLEGATE_TEST_LOG"
  fi
}

bool_value() {
  case ${1-} in
    1|true|TRUE|yes|YES|on|ON|enabled|ENABLED) printf '1\n' ;;
    0|false|FALSE|no|NO|off|OFF|disabled|DISABLED) printf '0\n' ;;
    *) return 1 ;;
  esac
}

read_key_value_file() {
  file=$1
  key=$2
  [ -f "$file" ] || return 1
  awk -F= -v wanted="$key" '$1 == wanted { print substr($0, index($0, "=") + 1); found = 1 } END { exit found ? 0 : 1 }' "$file"
}

plist_bool() {
  plist_file=$1
  key=$2
  [ -f "$plist_file" ] || return 1
  value=$("$plutil_cmd" -extract "$key" raw -o - "$plist_file" 2>/dev/null || true)
  case $value in
    yes|true|1) printf '1\n' ;;
    no|false|0) printf '0\n' ;;
    *) return 1 ;;
  esac
}

spctl_status_bool() {
  if [ -n "${APPLEGATE_TEST_SPCTL_STATUS:-}" ]; then
    spctl_status_output=$APPLEGATE_TEST_SPCTL_STATUS
  else
    spctl_status_output=$("$spctl_cmd" --status 2>/dev/null || true)
  fi
  case $spctl_status_output in
    *disabled*) printf '0\n' ;;
    *enabled*) printf '1\n' ;;
    *) return 1 ;;
  esac
}

gatekeeper_effective_current() {
  gatekeeper_effective_policy=$(plist_bool "$systempolicy_prefs" enabled 2>/dev/null || printf '1\n')
  gatekeeper_effective_assessment=$(spctl_status_bool 2>/dev/null || printf '1\n')
  if [ "$gatekeeper_effective_policy" = 0 ] && [ "$gatekeeper_effective_assessment" = 0 ]; then
    printf '0\n'
  else
    printf '1\n'
  fi
}

verify_gatekeeper_desired() {
  verify_gatekeeper_desired_value=$1
  verify_gatekeeper_policy=$(plist_bool "$systempolicy_prefs" enabled 2>/dev/null || printf '1\n')
  verify_gatekeeper_assessment=$(spctl_status_bool 2>/dev/null || printf '1\n')
  if [ "$verify_gatekeeper_desired_value" = 1 ]; then
    [ "$verify_gatekeeper_policy" = 1 ] && [ "$verify_gatekeeper_assessment" = 1 ]
  else
    [ "$verify_gatekeeper_policy" = 0 ] && [ "$verify_gatekeeper_assessment" = 0 ]
  fi
}

defaults_bool_for_user() {
  target_user=$1
  target_home=$2
  domain=$3
  key=$4
  value=$("$sudo_cmd" -u "$target_user" env HOME="$target_home" "$defaults_cmd" read "$domain" "$key" 2>/dev/null || true)
  case $value in
    1|true|TRUE|yes|YES) printf '1\n' ;;
    0|false|FALSE|no|NO) printf '0\n' ;;
    *) return 1 ;;
  esac
}

defaults_bool_system() {
  domain=$1
  key=$2
  value=$("$defaults_cmd" read "$domain" "$key" 2>/dev/null || true)
  case $value in
    1|true|TRUE|yes|YES) printf '1\n' ;;
    0|false|FALSE|no|NO) printf '0\n' ;;
    *) return 1 ;;
  esac
}

desired_file_for_home() {
  target_home=$1
  printf '%s\n' "$target_home/applegate/config/desired-state.env"
}

desired_bool() {
  desired_file=$1
  key=$2
  default_value=${3:-1}
  value=$(read_key_value_file "$desired_file" "$key" 2>/dev/null || printf '%s' "$default_value")
  bool_value "$value" 2>/dev/null || printf '%s\n' "$default_value"
}

resolved_desired_bool() {
  desired_file=$1
  key=$2
  override_key=${3-}
  override_value=${4-}
  default_value=${5:-1}

  if [ -n "$override_key" ] && [ "$key" = "$override_key" ]; then
    printf '%s\n' "$override_value"
    return 0
  fi
  desired_bool "$desired_file" "$key" "$default_value"
}

install_guardian() {
  install_user=$1
  install_uid=$2
  install_home=$3

  mkdir -p "$system_root" "$launchd_dir"
  cp "$0" "$installed_script"
  chmod 755 "$installed_script"

  cat > "$plist_path" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$guardian_label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$installed_script</string>
    <string>--tick</string>
    <string>$install_user</string>
    <string>$install_uid</string>
    <string>$install_home</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>3600</integer>
  <key>StandardOutPath</key><string>$log_path</string>
  <key>StandardErrorPath</key><string>$log_path</string>
</dict></plist>
PLIST

  record_test_command "launchctl bootout system/$guardian_label"
  if [ "${APPLEGATE_TEST_SKIP_LAUNCHCTL:-0}" != 1 ]; then
    "$launchctl_cmd" bootout "system/$guardian_label" >/dev/null 2>&1 || true
    "$launchctl_cmd" bootstrap system "$plist_path" >/dev/null 2>&1 || true
    "$launchctl_cmd" enable "system/$guardian_label" >/dev/null 2>&1 || true
    "$launchctl_cmd" kickstart -k "system/$guardian_label" >/dev/null 2>&1 || true
  else
    record_test_command "launchctl bootstrap system $plist_path"
    record_test_command "launchctl enable system/$guardian_label"
    record_test_command "launchctl kickstart -k system/$guardian_label"
  fi
  log_line "installed guardian for user=$install_user uid=$install_uid home=$install_home"
}

apply_quarantine_pref() {
  target_user=$1
  target_home=$2
  enabled=$3

  if [ "$enabled" = 1 ]; then
    record_test_command "defaults write com.apple.LaunchServices LSQuarantine -bool true"
    record_test_command "defaults write com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine -bool true"
    if [ "${APPLEGATE_TEST_SKIP_DEFAULTS:-0}" != 1 ]; then
      "$sudo_cmd" -u "$target_user" env HOME="$target_home" "$defaults_cmd" write com.apple.LaunchServices LSQuarantine -bool true
      "$sudo_cmd" -u "$target_user" env HOME="$target_home" "$defaults_cmd" write com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine -bool true
    fi
  else
    record_test_command "defaults write com.apple.LaunchServices LSQuarantine -bool false"
    record_test_command "defaults write com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine -bool false"
    if [ "${APPLEGATE_TEST_SKIP_DEFAULTS:-0}" != 1 ]; then
      "$sudo_cmd" -u "$target_user" env HOME="$target_home" "$defaults_cmd" write com.apple.LaunchServices LSQuarantine -bool false
      "$sudo_cmd" -u "$target_user" env HOME="$target_home" "$defaults_cmd" write com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine -bool false
    fi
  fi
}

apply_config_data_pref() {
  enabled=$1

  if [ "$enabled" = 1 ]; then
    record_test_command "defaults write $softwareupdate_domain ConfigDataInstall -bool true"
    if [ "${APPLEGATE_TEST_SKIP_DEFAULTS:-0}" != 1 ]; then
      "$defaults_cmd" write "$softwareupdate_domain" ConfigDataInstall -bool true
    fi
  else
    record_test_command "defaults write $softwareupdate_domain ConfigDataInstall -bool false"
    if [ "${APPLEGATE_TEST_SKIP_DEFAULTS:-0}" != 1 ]; then
      "$defaults_cmd" write "$softwareupdate_domain" ConfigDataInstall -bool false
    fi
  fi
}

set_systempolicy_enabled() {
  enabled=$1
  if [ -n "${APPLEGATE_TEST_LOG:-}" ]; then
    printf 'systempolicy enabled=%s\n' "$enabled" >> "$APPLEGATE_TEST_LOG"
  fi
  if [ "${APPLEGATE_TEST_SKIP_SYSTEMPOLICY_PREFS:-0}" = 1 ]; then
    return 0
  fi
  if [ ! -f "$systempolicy_prefs" ]; then
    "$plutil_cmd" -create xml1 "$systempolicy_prefs" >/dev/null 2>&1 || true
  fi
  "$plutil_cmd" -replace enabled -string "$enabled" "$systempolicy_prefs" >/dev/null 2>&1 \
    || "$plistbuddy_cmd" -c "Set :enabled $enabled" "$systempolicy_prefs" >/dev/null 2>&1 \
    || "$plistbuddy_cmd" -c "Add :enabled string $enabled" "$systempolicy_prefs" >/dev/null 2>&1
}

refresh_systempolicy_daemon() {
  if [ "${APPLEGATE_TEST_SKIP_KILLALL:-0}" = 1 ]; then
    return 0
  fi
  /usr/bin/killall syspolicyd >/dev/null 2>&1 || true
}

verify_systempolicy_enabled() {
  desired=$1
  if [ "${APPLEGATE_TEST_SKIP_SYSTEMPOLICY_PREFS:-0}" = 1 ]; then
    return 0
  fi
  actual=$(plist_bool "$systempolicy_prefs" enabled 2>/dev/null || printf 'unknown\n')
  [ "$actual" = "$desired" ]
}

write_gatekeeper_profile() {
  target_home=$1
  enabled=$2
  profile_dir="$target_home/applegate/profiles"
  profile_path="$profile_dir/AppleGate-Gatekeeper.mobileconfig"
  mkdir -p "$profile_dir"
  if [ "$enabled" = 1 ]; then
    assessment_xml='<true/>'
    identified_xml='<true/>'
    display_name='AppleGate Gatekeeper On'
  else
    assessment_xml='<false/>'
    identified_xml='<true/>'
    display_name='AppleGate Gatekeeper Off'
  fi

  cat > "$profile_path" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>PayloadContent</key>
  <array>
    <dict>
      <key>AllowIdentifiedDevelopers</key>
      $identified_xml
      <key>EnableAssessment</key>
      $assessment_xml
      <key>PayloadDisplayName</key>
      <string>AppleGate System Policy Control</string>
      <key>PayloadIdentifier</key>
      <string>$gatekeeper_payload_identifier</string>
      <key>PayloadType</key>
      <string>com.apple.systempolicy.control</string>
      <key>PayloadUUID</key>
      <string>6A0B72B1-2C8A-4D0B-9D2E-7257A32B70AB</string>
      <key>PayloadVersion</key>
      <integer>1</integer>
    </dict>
  </array>
  <key>PayloadDisplayName</key>
  <string>$display_name</string>
  <key>PayloadIdentifier</key>
  <string>$gatekeeper_profile_identifier</string>
  <key>PayloadOrganization</key>
  <string>AppleGate</string>
  <key>PayloadScope</key>
  <string>System</string>
  <key>PayloadType</key>
  <string>Configuration</string>
  <key>PayloadUUID</key>
  <string>03E42F7A-E10A-454E-A569-032442384836</string>
  <key>PayloadVersion</key>
  <integer>1</integer>
</dict>
</plist>
EOF
  chmod 644 "$profile_path"
  printf '%s\n' "$profile_path"
}

open_gatekeeper_profile() {
  target_user=$1
  target_home=$2
  enabled=$3
  profile_path=$(write_gatekeeper_profile "$target_home" "$enabled")
  record_test_command "open $profile_path"
  if [ -n "${APPLEGATE_TEST_OPEN_LOG:-}" ]; then
    printf '%s\n' "$profile_path" >> "$APPLEGATE_TEST_OPEN_LOG"
    return 0
  fi
  "$sudo_cmd" -u "$target_user" env HOME="$target_home" "$open_cmd" "$profile_path" >/dev/null 2>&1 || true
  log_line "opened gatekeeper profile for approval path=$profile_path enabled=$enabled"
}

apply_gatekeeper_pref() {
  desired=$1
  target_user=$2
  target_home=$3

  if [ "$desired" = 1 ]; then
    record_test_command "spctl --global-enable"
    if [ "${APPLEGATE_TEST_SKIP_SPCTL:-0}" != 1 ]; then
      if "$spctl_cmd" --global-enable >/dev/null 2>&1; then
        clear_backoff_failure gatekeeper
      else
        record_backoff_failure gatekeeper
        log_line "failed gatekeeper enable spctl step"
      fi
    fi
    set_systempolicy_enabled yes || {
      log_line "failed system policy prefs enable"
      return 1
    }
    refresh_systempolicy_daemon
    verify_gatekeeper_desired 1 || {
      log_line "gatekeeper did not stay enabled through direct controls"
      open_gatekeeper_profile "$target_user" "$target_home" 1
      return 0
    }
  else
    record_test_command "spctl --global-disable"
    if [ "${APPLEGATE_TEST_SKIP_SPCTL:-0}" != 1 ]; then
      if "$spctl_cmd" --global-disable >/dev/null 2>&1; then
        clear_backoff_failure gatekeeper
      else
        record_backoff_failure gatekeeper
        log_line "failed gatekeeper disable spctl step"
      fi
    fi
    set_systempolicy_enabled no || {
      log_line "failed system policy prefs disable"
      return 1
    }
    refresh_systempolicy_daemon
    verify_gatekeeper_desired 0 || {
      log_line "gatekeeper did not stay disabled through direct controls"
      open_gatekeeper_profile "$target_user" "$target_home" 0
      return 0
    }
  fi
}

apply_desired_state() {
  target_user=$1
  target_uid=$2
  target_home=$3
  override_key=${4-}
  override_enabled=${5-}
  desired_file=$(desired_file_for_home "$target_home")
  gatekeeper_desired=$(resolved_desired_bool "$desired_file" gatekeeper_assessments "$override_key" "$override_enabled" 1)
  quarantine_desired=$(resolved_desired_bool "$desired_file" download_quarantine "$override_key" "$override_enabled" 1)
  config_data_desired=$(resolved_desired_bool "$desired_file" background_security_updates "$override_key" "$override_enabled" 1)

  gatekeeper_current=$(gatekeeper_effective_current 2>/dev/null || printf 'unknown\n')
  if ! verify_gatekeeper_desired "$gatekeeper_desired"; then
    if [ "$action" = "--tick" ]; then
      log_line "skipped gatekeeper apply during periodic tick user=$target_user uid=$target_uid desired=$gatekeeper_desired current=$gatekeeper_current"
    else
      apply_gatekeeper_pref "$gatekeeper_desired" "$target_user" "$target_home" || {
        log_line "failed gatekeeper apply for user=$target_user uid=$target_uid desired=$gatekeeper_desired"
        return 1
      }
    fi
  fi

  quarantine_current=$(defaults_bool_for_user "$target_user" "$target_home" com.apple.LaunchServices LSQuarantine 2>/dev/null || printf 'unknown\n')
  if [ "$quarantine_current" != "$quarantine_desired" ]; then
    if apply_quarantine_pref "$target_user" "$target_home" "$quarantine_desired" >/dev/null 2>&1; then
      :
    else
      log_line "failed quarantine apply for user=$target_user uid=$target_uid"
    fi
  fi

  config_data_current=$(defaults_bool_system "$softwareupdate_domain" ConfigDataInstall 2>/dev/null || printf 'unknown\n')
  if [ "$config_data_current" != "$config_data_desired" ]; then
    if apply_config_data_pref "$config_data_desired" >/dev/null 2>&1; then
      :
    else
      log_line "failed config data apply for user=$target_user uid=$target_uid"
    fi
  fi

  log_line "applied state gatekeeper=$gatekeeper_desired quarantine=$quarantine_desired config_data=$config_data_desired user=$target_user uid=$target_uid"
}

action=${1-}
override_key=
override_enabled=
case $action in
  --install|--install-and-apply|--apply-now|--tick)
    target_user=${2-}
    target_uid=${3-}
    target_home=${4-}
    ;;
  --install-and-apply-one|--apply-one)
    override_key=${2-}
    override_enabled=$(bool_value "${3-}") || {
      printf '%s\n' "applegate-guardian: invalid override enabled value '${3-}'" >&2
      exit 1
    }
    target_user=${4-}
    target_uid=${5-}
    target_home=${6-}
    ;;
  *)
    target_user=${2-}
    target_uid=${3-}
    target_home=${4-}
    ;;
esac

[ -n "$action" ] || {
  printf '%s\n' 'applegate-guardian: action is required' >&2
  exit 1
}
[ -n "$target_user" ] || {
  printf '%s\n' 'applegate-guardian: USER is required' >&2
  exit 1
}
[ -n "$target_uid" ] || {
  printf '%s\n' 'applegate-guardian: UID is required' >&2
  exit 1
}
[ -n "$target_home" ] || {
  printf '%s\n' 'applegate-guardian: HOME is required' >&2
  exit 1
}

case $action in
  --install)
    install_guardian "$target_user" "$target_uid" "$target_home"
    ;;
  --install-and-apply)
    install_guardian "$target_user" "$target_uid" "$target_home"
    apply_desired_state "$target_user" "$target_uid" "$target_home"
    ;;
  --install-and-apply-one)
    install_guardian "$target_user" "$target_uid" "$target_home"
    apply_desired_state "$target_user" "$target_uid" "$target_home" "$override_key" "$override_enabled"
    ;;
  --apply-now|--tick)
    apply_desired_state "$target_user" "$target_uid" "$target_home"
    ;;
  --apply-one)
    apply_desired_state "$target_user" "$target_uid" "$target_home" "$override_key" "$override_enabled"
    ;;
  *)
    printf '%s\n' "applegate-guardian: unknown action '$action'" >&2
    exit 1
    ;;
esac
