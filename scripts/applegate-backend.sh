#!/bin/sh

case "${1-}" in
--help|--usage|-h)
  cat <<'USAGE'
Usage: applegate-backend.sh ACTION [ARGS...]

Actions:
  status-json
  set-desired KEY ENABLED
  apply-local KEY ENABLED

Keys:
  gatekeeper_assessments
  download_quarantine
  background_security_updates
USAGE
  exit 0
  ;;
esac

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

action=${1-}
shift || true

home=${HOME:?}
script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
app_home=${APPLEGATE_HOME:-"$home/applegate"}
config_dir="$app_home/config"
desired_file="$config_dir/desired-state.env"
spctl_cmd=${APPLEGATE_SPCTL:-/usr/sbin/spctl}
defaults_cmd=${APPLEGATE_DEFAULTS:-/usr/bin/defaults}
launchctl_cmd=${APPLEGATE_LAUNCHCTL:-/bin/launchctl}
guardian_label=com.applegate.guardian
guardian_plist=${APPLEGATE_GUARDIAN_PLIST:-/Library/LaunchDaemons/$guardian_label.plist}
guardian_script=${APPLEGATE_GUARDIAN_SCRIPT:-"/Library/Application Support/AppleGate/applegate-guardian.sh"}
guardian_contract=2026-06-no-periodic-spctl
systempolicy_prefs=${APPLEGATE_SYSTEMPOLICY_PREFS:-/var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist}
csrutil_cmd=${APPLEGATE_CSRUTIL:-/usr/bin/csrutil}
nvram_cmd=${APPLEGATE_NVRAM:-/usr/sbin/nvram}
softwareupdate_domain=${APPLEGATE_SOFTWAREUPDATE_DOMAIN:-/Library/Preferences/com.apple.SoftwareUpdate}

bool_value() {
  case ${1-} in
    1|true|TRUE|yes|YES|on|ON|enabled|ENABLED) printf '1\n' ;;
    0|false|FALSE|no|NO|off|OFF|disabled|DISABLED) printf '0\n' ;;
    *) return 1 ;;
  esac
}

json_string() {
  value=$(printf '%s' "${1-}" | tr '\n' ' ' | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf '"%s"' "$value"
}

ensure_config_dir() {
  mkdir -p "$config_dir"
}

read_key_value_file() {
  file=$1
  key=$2
  [ -f "$file" ] || return 1
  awk -F= -v wanted="$key" '$1 == wanted { print substr($0, index($0, "=") + 1); found = 1 } END { exit found ? 0 : 1 }' "$file"
}

write_key_value_file() {
  file=$1
  key=$2
  value=$3
  ensure_config_dir
  tmp_file=$file.$$
  if [ -f "$file" ]; then
    awk -F= -v wanted="$key" '$1 != wanted { print $0 }' "$file" > "$tmp_file"
  else
    : > "$tmp_file"
  fi
  printf '%s=%s\n' "$key" "$value" >> "$tmp_file"
  mv "$tmp_file" "$file"
}

desired_bool() {
  key=$1
  default_value=${2:-1}
  value=$(read_key_value_file "$desired_file" "$key" 2>/dev/null || printf '%s' "$default_value")
  bool_value "$value" 2>/dev/null || printf '%s\n' "$default_value"
}

defaults_bool() {
  domain=$1
  key=$2
  default_value=${3:-1}
  value=$("$defaults_cmd" read "$domain" "$key" 2>/dev/null || true)
  case $value in
    1|true|TRUE|yes|YES) printf '1\n' ;;
    0|false|FALSE|no|NO) printf '0\n' ;;
    *) printf '%s\n' "$default_value" ;;
  esac
}

path_exists_bool() {
  path=$1
  if [ -e "$path" ]; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

gatekeeper_assessment_current() {
  if [ -n "${APPLEGATE_TEST_SPCTL_STATUS:-}" ]; then
    output=$APPLEGATE_TEST_SPCTL_STATUS
    case $output in
      *disabled*) printf '0\n' ;;
      *enabled*) printf '1\n' ;;
      *) printf '1\n' ;;
    esac
    return 0
  fi
  output=$("$spctl_cmd" --status 2>/dev/null || true)
  case $output in
    *disabled*) printf '0\n' ;;
    *enabled*) printf '1\n' ;;
    *) printf '1\n' ;;
  esac
}

gatekeeper_policy_current() {
  if [ -n "${APPLEGATE_TEST_GATEKEEPER_POLICY:-}" ]; then
    bool_value "$APPLEGATE_TEST_GATEKEEPER_POLICY"
    return 0
  fi
  if [ -f "$systempolicy_prefs" ]; then
    prefs_enabled=$(plutil -extract enabled raw -o - "$systempolicy_prefs" 2>/dev/null || true)
    case $prefs_enabled in
      yes|true|1) printf '1\n'; return 0 ;;
      no|false|0) printf '0\n'; return 0 ;;
    esac
  fi
  printf '1\n'
}

gatekeeper_current() {
  assessment=$1
  policy=$2
  if [ "$assessment" = 0 ] && [ "$policy" = 0 ]; then
    printf '0\n'
  else
    printf '1\n'
  fi
}

gatekeeper_dropdown_label() {
  policy=$1
  if [ "$policy" = 1 ]; then
    printf '%s\n' "App Store & Known Developers"
  else
    printf '%s\n' "Anywhere"
  fi
}

gatekeeper_status_label() {
  assessment=$1
  policy=$2
  if [ "$assessment" = 0 ] && [ "$policy" = 0 ]; then
    printf '%s\n' 'Off'
  elif [ "$assessment" = 1 ] && [ "$policy" = 1 ]; then
    printf '%s\n' 'On'
  else
    printf '%s\n' 'Partially On'
  fi
}

quarantine_current() {
  if [ -n "${APPLEGATE_TEST_QUARANTINE_CURRENT:-}" ]; then
    bool_value "$APPLEGATE_TEST_QUARANTINE_CURRENT"
    return 0
  fi
  primary=$(defaults_bool com.apple.LaunchServices LSQuarantine '')
  if [ -n "$primary" ]; then
    printf '%s\n' "$primary"
    return 0
  fi
  secondary=$(defaults_bool com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine '')
  if [ -n "$secondary" ]; then
    printf '%s\n' "$secondary"
    return 0
  fi
  printf '1\n'
}

kext_consent_current() {
  if [ -n "${APPLEGATE_TEST_KEXT_STATUS:-}" ]; then
    output=$APPLEGATE_TEST_KEXT_STATUS
  else
    output=$("$spctl_cmd" kext-consent status 2>/dev/null || true)
  fi
  case $output in
    *ENABLED*) printf '1\n' ;;
    *DISABLED*) printf '0\n' ;;
    *) printf '1\n' ;;
  esac
}

sip_current() {
  output=$("$csrutil_cmd" status 2>/dev/null || true)
  case $output in
    *enabled*) printf '1\n' ;;
    *disabled*) printf '0\n' ;;
    *) printf '1\n' ;;
  esac
}

authenticated_root_current() {
  output=$("$csrutil_cmd" authenticated-root status 2>/dev/null || true)
  case $output in
    *enabled*) printf '1\n' ;;
    *disabled*) printf '0\n' ;;
    *) printf '1\n' ;;
  esac
}

amfi_current() {
  boot_args=$("$nvram_cmd" boot-args 2>/dev/null || true)
  case $boot_args in
    *amfi_get_out_of_my_way=1*|*cs_enforcement_disable=1*) printf '0\n' ;;
    *) printf '1\n' ;;
  esac
}

config_data_current() {
  defaults_bool "$softwareupdate_domain" ConfigDataInstall 1
}

guardian_installed() {
  if [ -n "${APPLEGATE_TEST_GUARDIAN_INSTALLED:-}" ]; then
    bool_value "$APPLEGATE_TEST_GUARDIAN_INSTALLED"
    return 0
  fi
  if [ -f "$guardian_plist" ] && [ -x "$guardian_script" ]; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

guardian_loaded() {
  if [ -n "${APPLEGATE_TEST_GUARDIAN_LOADED:-}" ]; then
    bool_value "$APPLEGATE_TEST_GUARDIAN_LOADED"
    return 0
  fi
  if "$launchctl_cmd" print "system/$guardian_label" >/dev/null 2>&1; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

guardian_current() {
  if [ -n "${APPLEGATE_TEST_GUARDIAN_CURRENT:-}" ]; then
    bool_value "$APPLEGATE_TEST_GUARDIAN_CURRENT"
    return 0
  fi
  [ -x "$guardian_script" ] || return 1
  [ -f "$guardian_plist" ] || return 1
  grep -F "APPLEGATE_GUARDIAN_CONTRACT=$guardian_contract" "$guardian_script" >/dev/null 2>&1 || return 1
  grep -F "<string>$guardian_script</string>" "$guardian_plist" >/dev/null 2>&1 || return 1
  grep -F '<string>--tick</string>' "$guardian_plist" >/dev/null 2>&1 || return 1
  grep -F '<integer>3600</integer>' "$guardian_plist" >/dev/null 2>&1 || return 1
  if grep -F '<string>/bin/sh</string>' "$guardian_plist" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

guardian_status_label() {
  installed=$1
  loaded=$2
  current=$3
  if [ "$installed" != 1 ]; then
    printf '%s\n' 'Missing'
  elif [ "$current" != 1 ]; then
    printf '%s\n' 'Needs Repair'
  elif [ "$loaded" = 1 ]; then
    printf '%s\n' 'Active'
  else
    printf '%s\n' 'Installed'
  fi
}

status_json() {
  gatekeeper_assessment_now=$(gatekeeper_assessment_current)
  gatekeeper_policy_now=$(gatekeeper_policy_current)
  gatekeeper_now=$(gatekeeper_current "$gatekeeper_assessment_now" "$gatekeeper_policy_now")
  quarantine_now=$(quarantine_current)
  kext_now=$(kext_consent_current)
  sip_now=$(sip_current)
  authenticated_root_now=$(authenticated_root_current)
  amfi_now=$(amfi_current)
  config_data_now=$(config_data_current)
  xprotect_now=$(path_exists_bool /Library/Apple/System/Library/CoreServices/XProtect.bundle)
  xprotect_remediator_now=$(path_exists_bool /Library/Apple/System/Library/CoreServices/XProtect.app)
  gatekeeper_desired=$(desired_bool gatekeeper_assessments 1)
  quarantine_desired=$(desired_bool download_quarantine 1)
  config_data_desired=$(desired_bool background_security_updates 1)
  installed=$(guardian_installed)
  loaded=$(guardian_loaded)
  current=0
  if [ "$installed" = 1 ] && guardian_current; then
    current=1
  fi
  stale=0
  if [ "$installed" = 1 ] && [ "$current" != 1 ]; then
    stale=1
  fi
  guardian_label_text=$(guardian_status_label "$installed" "$loaded" "$current")
  gatekeeper_label=$(gatekeeper_dropdown_label "$gatekeeper_policy_now")
  gatekeeper_status=$(gatekeeper_status_label "$gatekeeper_assessment_now" "$gatekeeper_policy_now")

  printf '{'
  printf '"success":true,'
  printf '"app_home":%s,' "$(json_string "$app_home")"
  printf '"desired_file":%s,' "$(json_string "$desired_file")"
  printf '"guardian":{"installed":%s,"loaded":%s,"current":%s,"stale":%s,"status_label":%s},' \
    "$( [ "$installed" = 1 ] && printf true || printf false )" \
    "$( [ "$loaded" = 1 ] && printf true || printf false )" \
    "$( [ "$current" = 1 ] && printf true || printf false )" \
    "$( [ "$stale" = 1 ] && printf true || printf false )" \
    "$(json_string "$guardian_label_text")"
  printf '"gatekeeper_assessments":{"desired":%s,"enabled":%s,"recommended_on":false,"mutable":true,"mode_label":%s,"status_label":%s,"assessment_enabled":%s,"install_source_restricted":%s},' \
    "$( [ "$gatekeeper_desired" = 1 ] && printf true || printf false )" \
    "$( [ "$gatekeeper_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$gatekeeper_label")" \
    "$(json_string "$gatekeeper_status")" \
    "$( [ "$gatekeeper_assessment_now" = 1 ] && printf true || printf false )" \
    "$( [ "$gatekeeper_policy_now" = 1 ] && printf true || printf false )"
  printf '"download_quarantine":{"desired":%s,"enabled":%s,"recommended_on":false,"mutable":true},' \
    "$( [ "$quarantine_desired" = 1 ] && printf true || printf false )" \
    "$( [ "$quarantine_now" = 1 ] && printf true || printf false )"
  printf '"notarization":{"enabled":%s,"recommended_on":false,"mutable":false,"restriction":"Follows Gatekeeper and launch checks","status_label":%s},' \
    "$( [ "$gatekeeper_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$gatekeeper_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"xprotect":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"No supported off switch from normal macOS","status_label":%s},' \
    "$( [ "$xprotect_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$xprotect_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"xprotect_remediator":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Background malware remediation","status_label":%s},' \
    "$( [ "$xprotect_remediator_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$xprotect_remediator_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"background_security_updates":{"desired":%s,"enabled":%s,"recommended_on":true,"mutable":true,"restriction":"Admin setting. AppleGate can change and guard this here.","status_label":%s},' \
    "$( [ "$config_data_desired" = 1 ] && printf true || printf false )" \
    "$( [ "$config_data_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$config_data_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"tcc":{"enabled":true,"recommended_on":true,"mutable":false,"restriction":"Per-app consent system for files, camera, microphone, Accessibility, Automation, and more","status_label":"On"},'
  printf '"app_sandbox":{"enabled":true,"recommended_on":true,"mutable":false,"restriction":"Applies to sandboxed apps only","status_label":"Per App"},'
  printf '"library_validation":{"enabled":true,"recommended_on":true,"mutable":false,"restriction":"Applies to hardened apps only","status_label":"Per App"},'
  printf '"mandatory_code_signing":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Built into macOS app security","status_label":%s},' \
    "$( [ "$amfi_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$amfi_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"amfi":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Kernel-level code-signing enforcement","status_label":%s},' \
    "$( [ "$amfi_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$amfi_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"system_integrity_protection":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Recovery OS only","status_label":%s},' \
    "$( [ "$sip_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$sip_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"sealed_system_volume":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Recovery OS only","status_label":%s},' \
    "$( [ "$authenticated_root_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$( [ "$authenticated_root_now" = 1 ] && printf 'On' || printf 'Off' )")"
  printf '"background_task_management":{"enabled":true,"recommended_on":true,"mutable":false,"restriction":"Per-item approval prompts in System Settings","status_label":"On"},'
  printf '"lockdown_mode":{"enabled":false,"recommended_on":true,"mutable":false,"restriction":"Privacy & Security; detection not yet implemented","status_label":"Unknown"},'
  printf '"kernel_extension_user_consent":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Recovery OS only"},' \
    "$( [ "$kext_now" = 1 ] && printf true || printf false )"
  printf '"xprotect_and_revocation":{"enabled":true,"recommended_on":true,"mutable":false,"restriction":"No supported off switch from normal macOS","status_label":"On"}'
  printf '}\n'
}

apply_local() {
  key=${1-}
  enabled=${2-}
  enabled=$(bool_value "$enabled")
  case $key in
    download_quarantine)
      if [ -n "${APPLEGATE_TEST_APPLY_LOCAL_LOG:-}" ]; then
        printf 'download_quarantine=%s\n' "$enabled" >> "$APPLEGATE_TEST_APPLY_LOCAL_LOG"
        return 0
      fi
      if [ "$enabled" = 1 ]; then
        "$defaults_cmd" write com.apple.LaunchServices LSQuarantine -bool true
        "$defaults_cmd" write com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine -bool true
      else
        "$defaults_cmd" write com.apple.LaunchServices LSQuarantine -bool false
        "$defaults_cmd" write com.apple.LaunchServices/com.apple.launchservices.secure LSQuarantine -bool false
      fi
      ;;
    *)
      printf '%s\n' "applegate-backend: apply-local does not support key '$key'" >&2
      exit 1
      ;;
  esac
}

case $action in
  status-json)
    status_json
    ;;
  set-desired)
    key=${1-}
    enabled=${2-}
    case $key in
      gatekeeper_assessments|download_quarantine|background_security_updates) ;;
      *)
        printf '%s\n' "applegate-backend: unsupported desired-state key '$key'" >&2
        exit 1
        ;;
    esac
    write_key_value_file "$desired_file" "$key" "$(bool_value "$enabled")"
    printf '{"success":true}\n'
    ;;
  apply-local)
    apply_local "${1-}" "${2-}"
    printf '{"success":true}\n'
    ;;
  *)
    printf '%s\n' "applegate-backend: unknown action '$action'" >&2
    exit 1
    ;;
esac
