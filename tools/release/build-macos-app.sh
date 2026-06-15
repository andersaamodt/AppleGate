#!/bin/sh
set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd -P)
. "$SCRIPT_DIR/common.sh"

out_dir=${1-$(applegate_packaging_dist_dir)}
version=$(applegate_version "$ROOT_DIR")
app_name="AppleGate.app"
scratch_path=$(applegate_packaging_scratch_dir)
package_dir=$(applegate_native_macos_package_dir)

mkdir -p "$out_dir"
out_dir=$(CDPATH= cd -- "$out_dir" && pwd -P)
app_root="$out_dir/$app_name"
macos_dir="$app_root/Contents/MacOS"
resources_dir="$app_root/Contents/Resources"
zip_path="$out_dir/applegate-$version-macos.zip"

rm -rf "$scratch_path"
[ -f "$package_dir/Package.swift" ] || {
  printf '%s\n' "build-macos-app: native package is missing; run 'sh scripts/render-native-desktop.sh' first" >&2
  exit 1
}
swift build --package-path "$package_dir" --scratch-path "$scratch_path" -c release >/dev/null

build_root=$(find "$scratch_path" -path '*/release/applegate' -type f | head -n 1)
[ -n "$build_root" ] || {
  printf '%s\n' 'build-macos-app: release binary not found' >&2
  exit 1
}
resource_bundle=$(find "$scratch_path" -path '*/release/applegate_App.bundle' -type d | head -n 1)

rm -rf "$app_root"
mkdir -p "$macos_dir" "$resources_dir"
cp "$build_root" "$macos_dir/AppleGate"
chmod +x "$macos_dir/AppleGate"
if [ -n "$resource_bundle" ]; then
  cp -R "$resource_bundle" "$resources_dir/"
fi

cat > "$app_root/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>AppleGate</string>
<key>CFBundleDisplayName</key><string>AppleGate</string>
<key>CFBundleIdentifier</key><string>com.applegate.app</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleExecutable</key><string>AppleGate</string>
</dict></plist>
PLIST

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - --identifier com.applegate.app "$app_root" >/dev/null 2>&1 || true
fi

rm -f "$zip_path"
(
  cd "$out_dir"
  ditto -c -k --sequesterRsrc --keepParent "$app_name" "$zip_path"
)
printf 'artifact=%s\n' "$zip_path"
printf 'app=%s\n' "$app_root"
