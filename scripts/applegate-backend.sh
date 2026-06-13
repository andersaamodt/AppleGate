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
guardian_plist=/Library/LaunchDaemons/$guardian_label.plist
guardian_script="/Library/Application Support/AppleGate/applegate-guardian.sh"
systempolicy_prefs=${APPLEGATE_SYSTEMPOLICY_PREFS:-/var/db/SystemPolicyConfiguration/SystemPolicy-prefs.plist}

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

gatekeeper_current() {
  if [ -n "${APPLEGATE_TEST_SPCTL_STATUS:-}" ]; then
    output=$APPLEGATE_TEST_SPCTL_STATUS
    case $output in
      *enabled*) printf '1\n' ;;
      *disabled*) printf '0\n' ;;
      *) printf '1\n' ;;
    esac
    return 0
  fi
  if [ -f "$systempolicy_prefs" ]; then
    prefs_enabled=$(plutil -extract enabled raw -o - "$systempolicy_prefs" 2>/dev/null || true)
    case $prefs_enabled in
      yes|true|1) printf '1\n'; return 0 ;;
      no|false|0) printf '0\n'; return 0 ;;
    esac
  fi
  output=$("$spctl_cmd" --status 2>/dev/null || true)
  case $output in
    *enabled*) printf '1\n' ;;
    *disabled*) printf '0\n' ;;
    *) printf '1\n' ;;
  esac
}

gatekeeper_dropdown_label() {
  enabled=$1
  if [ "$enabled" = 1 ]; then
    printf '%s\n' "App Store & Known Developers"
  else
    printf '%s\n' "Anywhere"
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

status_json() {
  gatekeeper_now=$(gatekeeper_current)
  quarantine_now=$(quarantine_current)
  kext_now=$(kext_consent_current)
  gatekeeper_desired=$(desired_bool gatekeeper_assessments 1)
  quarantine_desired=$(desired_bool download_quarantine 1)
  installed=$(guardian_installed)
  loaded=$(guardian_loaded)
  gatekeeper_label=$(gatekeeper_dropdown_label "$gatekeeper_now")

  printf '{'
  printf '"success":true,'
  printf '"app_home":%s,' "$(json_string "$app_home")"
  printf '"desired_file":%s,' "$(json_string "$desired_file")"
  printf '"guardian":{"installed":%s,"loaded":%s},' \
    "$( [ "$installed" = 1 ] && printf true || printf false )" \
    "$( [ "$loaded" = 1 ] && printf true || printf false )"
  printf '"gatekeeper_assessments":{"desired":%s,"enabled":%s,"recommended_on":false,"mutable":true,"mode_label":%s},' \
    "$( [ "$gatekeeper_desired" = 1 ] && printf true || printf false )" \
    "$( [ "$gatekeeper_now" = 1 ] && printf true || printf false )" \
    "$(json_string "$gatekeeper_label")"
  printf '"download_quarantine":{"desired":%s,"enabled":%s,"recommended_on":false,"mutable":true},' \
    "$( [ "$quarantine_desired" = 1 ] && printf true || printf false )" \
    "$( [ "$quarantine_now" = 1 ] && printf true || printf false )"
  printf '"kernel_extension_user_consent":{"enabled":%s,"recommended_on":true,"mutable":false,"restriction":"Recovery OS only"},' \
    "$( [ "$kext_now" = 1 ] && printf true || printf false )"
  printf '"xprotect_and_revocation":{"enabled":true,"recommended_on":true,"mutable":false,"restriction":"No supported off switch from normal macOS"}'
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
      gatekeeper_assessments|download_quarantine) ;;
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
