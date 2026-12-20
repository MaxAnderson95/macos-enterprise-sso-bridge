#!/bin/bash
# Build the installer package into dist/ from the app and the two native-messaging
# host manifests. With INSTALLER_IDENTITY set (a Developer ID Installer common name,
# looked up in SIGNING_KEYCHAIN when that is set too) the package is signed; without
# it, as in local builds and PR CI, the package is unsigned. The app inside is signed
# by build-app.sh from CODESIGN_IDENTITY either way. APP_VERSION (default 0.0.0)
# names the package and is passed to build-app.sh.
set -euo pipefail

if [[ $# -gt 0 ]]; then
	echo "usage: [APP_VERSION=X.Y.Z] build-pkg.sh" >&2
	exit 2
fi

version="${APP_VERSION:-0.0.0}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
staging="$repo_root/dist/pkgroot"
pkg="$repo_root/dist/EnterpriseSSOBridge-$version.pkg"

# One version input for the whole package: build-app.sh validates APP_VERSION and puts
# it in Info.plist, and pkgbuild carries the same string in the receipt.
APP_VERSION="$version" "$repo_root/packaging/build-app.sh"

rm -rf "$staging"
mkdir -p "$staging/Applications"
cp -R "$repo_root/dist/Enterprise SSO Bridge.app" "$staging/Applications/"

node "$repo_root/tools/native-host-manifests.mjs" --root "$staging"

# The payload's modes come from whoever ran this, and --ownership recommended hands the
# result to root. Under a umask of 077 that installs a root-owned 0700 app and 0600
# manifests, which the browser running as the user cannot traverse or read, so the
# package builds fine and the Bridge never launches. Set them here instead of inheriting
# them. A file that is executable at all stays executable for everyone, which covers the
# Bridge and Sparkle's Autoupdate and Updater; symlinks get the same mode as directories
# so the payload has no entry an ordinary user appears unable to read.
find "$staging" -type d -exec chmod 0755 {} +
find "$staging" -type l -exec chmod -h 0755 {} +
find "$staging" -type f -perm +0111 -exec chmod 0755 {} +
find "$staging" -type f ! -perm +0111 -exec chmod 0644 {} +

# pkgbuild marks a bundle relocatable by default, which means an install can follow a
# copy the user moved elsewhere. Both native-messaging manifests name the executable
# inside /Applications by absolute path, so an install that lands anywhere else leaves
# both browsers unable to spawn the Bridge.
component="$repo_root/dist/component.plist"
pkgbuild --analyze --root "$staging" "$component" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool false "$component"
# Version checking would make Installer skip an installed bundle it considers newer.
# CFBundleVersion is a build timestamp, so a local build would block a later install
# of an older-built release; the package should always install the Bridge it carries.
plutil -replace 0.BundleIsVersionChecked -bool false "$component"

# Payload only: no --scripts, so nothing runs as root at install time. Both manifest
# directories under /Library are root-writable and system-wide, which is why no
# postinstall step is needed to place them per user.
package=(
	pkgbuild
	--root "$staging"
	--component-plist "$component"
	--install-location /
	--identifier tech.maxanderson.enterprise-sso-bridge
	--version "$version"
	--ownership recommended
)
if [[ -n "${INSTALLER_IDENTITY:-}" ]]; then
	package+=(--sign "$INSTALLER_IDENTITY" --timestamp)
	[[ -z "${SIGNING_KEYCHAIN:-}" ]] || package+=(--keychain "$SIGNING_KEYCHAIN")
fi

rm -f "$pkg"
"${package[@]}" "$pkg"

echo "built $pkg ($version)"
