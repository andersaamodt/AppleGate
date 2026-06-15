#!/bin/sh

set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
project_dir=$(CDPATH= cd -- "$script_dir/.." && pwd -P)
# shellcheck source=../tools/release/common.sh
. "$project_dir/tools/release/common.sh"
ir_path="$project_dir/app-blueprint/app.ir.yaml"
schema_path="$project_dir/schemas/native-desktop-ir-v1.json"
legacy_generated_root="$project_dir/generated"
generated_root=$(applegate_generated_root)
macos_dir="$generated_root/macos"

sh "$script_dir/validate-native-desktop-ir.sh" "$ir_path" "$schema_path" >/dev/null

app_name=$(jq -r '.app.name' "$ir_path")
app_id=$(jq -r '.app.id' "$ir_path")
window_title=$(jq -r '.app.window.title // .app.name' "$ir_path")

escape_sed_replacement() {
  printf '%s' "$1" | sed 's/[\/&]/\\&/g'
}

render_template() {
  src=$1
  dst=$2
  mkdir -p "$(dirname "$dst")"
  escaped_name=$(escape_sed_replacement "$app_name")
  escaped_id=$(escape_sed_replacement "$app_id")
  escaped_title=$(escape_sed_replacement "$window_title")
  escaped_project_dir=$(escape_sed_replacement "$project_dir")
  sed \
    -e "s/__APP_NAME__/$escaped_name/g" \
    -e "s/__APP_ID__/$escaped_id/g" \
    -e "s/__WINDOW_TITLE__/$escaped_title/g" \
    -e "s#__PROJECT_DIR__#$escaped_project_dir#g" \
    "$src" > "$dst"
}

mkdir -p "$(dirname "$generated_root")"
if [ -d "$legacy_generated_root" ]; then
  if [ ! -e "$generated_root" ] || [ -z "$(find "$generated_root" -mindepth 1 -maxdepth 1 2>/dev/null | head -n 1)" ]; then
    rm -rf "$generated_root"
    mv "$legacy_generated_root" "$generated_root"
  else
    rm -rf "$legacy_generated_root"
  fi
fi

rm -rf "$macos_dir"
mkdir -p "$macos_dir/Sources/App/Resources"

cat > "$macos_dir/Package.swift" <<EOF
// Generated from templates/macos/App.swift.template. Regenerate with scripts/render-native-desktop.sh.
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "$app_id",
  platforms: [
    .macOS(.v13)
  ],
  products: [
    .executable(name: "$app_id", targets: ["App"])
  ],
  targets: [
    .executableTarget(
      name: "App",
      path: "Sources/App",
      resources: [
        .process("Resources")
      ]
    )
  ]
)
EOF

render_template "$project_dir/templates/macos/App.swift.template" "$macos_dir/Sources/App/App.swift"
cp "$project_dir/scripts/applegate-backend.sh" "$macos_dir/Sources/App/Resources/applegate-backend.sh"
cp "$project_dir/scripts/applegate-guardian.sh" "$macos_dir/Sources/App/Resources/applegate-guardian.sh"
chmod +x "$macos_dir/Sources/App/Resources/applegate-backend.sh" "$macos_dir/Sources/App/Resources/applegate-guardian.sh"

printf 'status=ok\n'
printf 'ir=%s\n' "$ir_path"
printf 'macos=%s\n' "$macos_dir"
