#!/bin/sh
set -eu

applegate_version() {
  root=${1-}
  [ -n "$root" ] || return 1
  if [ -f "$root/VERSION" ]; then
    sed -n '1p' "$root/VERSION"
    return 0
  fi
  printf '%s\n' '0.0.0'
}

applegate_packaging_state_root() {
  printf '%s\n' "${APPLEGATE_BUILD_STATE_ROOT:-${XDG_STATE_HOME:-$HOME/.local/state}/applegate}"
}

applegate_generated_root() {
  printf '%s\n' "${APPLEGATE_GENERATED_ROOT:-$(applegate_packaging_state_root)/generated}"
}

applegate_native_macos_package_dir() {
  printf '%s\n' "${APPLEGATE_NATIVE_MACOS_PACKAGE_DIR:-$(applegate_generated_root)/macos}"
}

applegate_packaging_dist_dir() {
  printf '%s\n' "${APPLEGATE_DIST_DIR:-$(applegate_packaging_state_root)/dist}"
}

applegate_packaging_scratch_dir() {
  printf '%s\n' "${APPLEGATE_SWIFTPM_SCRATCH:-$(applegate_packaging_state_root)/build/swiftpm}"
}

applegate_macos_codesign_identity() {
  if [ -n "${WIZARDRY_CODESIGN_IDENTITY-}" ]; then
    printf '%s\n' "$WIZARDRY_CODESIGN_IDENTITY"
    return 0
  fi
  default_identity="Artificer Local Development Code Signing"
  if command -v security >/dev/null 2>&1 \
      && security find-certificate -c "$default_identity" >/dev/null 2>&1; then
    printf '%s\n' "$default_identity"
    return 0
  fi
  printf '%s\n' "-"
}

applegate_scrub_macos_bundle_launch_metadata() {
  bundle_path=${1-}
  [ -d "$bundle_path" ] || return 1
  command -v xattr >/dev/null 2>&1 || return 0
  for attr_name in \
    com.apple.quarantine \
    com.apple.provenance \
    com.apple.macl \
    com.apple.FinderInfo \
    com.apple.ResourceFork
  do
    xattr -r -d "$attr_name" "$bundle_path" >/dev/null 2>&1 || true
  done
}

applegate_ensure_macos_bundle_signature() {
  bundle_path=${1-}
  [ -d "$bundle_path" ] || return 1
  command -v codesign >/dev/null 2>&1 || return 0
  applegate_scrub_macos_bundle_launch_metadata "$bundle_path"
  signing_identity=$(applegate_macos_codesign_identity)
  [ -n "$signing_identity" ] || signing_identity=-
  codesign --force --deep --sign "$signing_identity" --identifier com.applegate.app "$bundle_path" >/dev/null 2>&1 || return 1
  codesign --verify --deep --strict "$bundle_path" >/dev/null 2>&1
}
