#!/bin/sh

set -eu

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
project_dir=$(CDPATH= cd -- "$script_dir/../.." && pwd -P)
template="$project_dir/templates/macos/App.swift.template"

grep -F 'var current: Bool' "$template" >/dev/null
grep -F 'var stale: Bool' "$template" >/dev/null
grep -F 'var statusLabel: String' "$template" >/dev/null
grep -F 'case statusLabel = "status_label"' "$template" >/dev/null
grep -F 'GuardianBadge(status: status.guardian)' "$template" >/dev/null
grep -F 'Text("Guardian \(status.statusLabel)")' "$template" >/dev/null
grep -F '.background(status.current && status.loaded ? Color.green.opacity(0.16) : Color.orange.opacity(0.16))' "$template" >/dev/null

printf '%s\n' "ok"
