#!/bin/sh

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

ir_path=${1:-app-blueprint/app.ir.yaml}
schema_path=${2:-schemas/native-desktop-ir-v1.json}

case "$ir_path" in
  *'
'*) printf '%s\n' "native-desktop-ir: IR path must not contain line breaks." >&2; exit 1 ;;
esac
case "$schema_path" in
  *'
'*) printf '%s\n' "native-desktop-ir: schema path must not contain line breaks." >&2; exit 1 ;;
esac

command -v jq >/dev/null 2>&1 || {
  printf '%s\n' "native-desktop-ir: jq is required to validate the canonical IR." >&2
  exit 1
}

[ -f "$ir_path" ] || {
  printf '%s\n' "native-desktop-ir: IR file not found: $ir_path" >&2
  exit 1
}

[ -f "$schema_path" ] || {
  printf '%s\n' "native-desktop-ir: schema file not found: $schema_path" >&2
  exit 1
}

jq empty "$ir_path" >/dev/null 2>&1 || {
  printf '%s\n' "native-desktop-ir: canonical IR must stay valid YAML 1.2 JSON-compatible syntax." >&2
  exit 1
}

jq -e '.version == "native-desktop-ir/v1"' "$ir_path" >/dev/null 2>&1 || {
  printf '%s\n' "native-desktop-ir: version must be native-desktop-ir/v1." >&2
  exit 1
}

jq -e '
  (.app.id | type == "string" and length > 0) and
  (.app.name | type == "string" and length > 0) and
  (.app.window.title | type == "string" and length > 0) and
  (.app.targets | type == "array" and . == ["macos"])
' "$ir_path" >/dev/null 2>&1 || {
  printf '%s\n' "native-desktop-ir: AppleGate requires non-empty app.id, app.name, app.window.title, and a macos-only target list." >&2
  exit 1
}

printf 'status=ok\n'

