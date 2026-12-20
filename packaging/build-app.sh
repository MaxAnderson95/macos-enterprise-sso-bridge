#!/bin/bash
# Build "Enterprise SSO Bridge.app" into dist/ from the Swift package and sign it with
# CODESIGN_IDENTITY, or ad-hoc when that is unset. APP_VERSION (default 0.0.0) becomes
# CFBundleShortVersionString; CFBundleVersion is the UTC build time.
set -euo pipefail

if [[ $# -gt 0 ]]; then
	echo "usage: [APP_VERSION=X.Y.Z] build-app.sh" >&2
	exit 2
fi

version="${APP_VERSION:-0.0.0}"

# CFBundleShortVersionString takes MAJOR.MINOR.PATCH only, so a release passes the
# tag's version with any -rcN suffix removed.
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
	echo "build-app.sh: APP_VERSION must be MAJOR.MINOR.PATCH, got '$version'" >&2
	exit 2
fi
build="$(date -u +%Y%m%d%H%M%S)"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="$repo_root/dist/Enterprise SSO Bridge.app"

swift build --package-path "$repo_root/bridge" -c release

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$repo_root/bridge/.build/release/enterprise-sso-bridge" "$app/Contents/MacOS/enterprise-sso-bridge"
cp "$repo_root/assets/EnterpriseSSOBridge.icns" "$app/Contents/Resources/EnterpriseSSOBridge.icns"
cp "$repo_root/packaging/Info.plist" "$app/Contents/Info.plist"

plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$app/Contents/Info.plist"

# CODESIGN_IDENTITY is the Developer ID Application identity in a release and unset
# everywhere else, which signs ad-hoc. Hardened runtime is on either way, so local
# builds and PR CI run the same way the notarized release does.
identity="${CODESIGN_IDENTITY:--}"
sign=(codesign --force --options runtime --sign "$identity")
[[ "$identity" == - ]] || sign+=(--timestamp)
"${sign[@]}" "$app"
codesign --verify --strict "$app"

echo "built $app ($version, build $build)"
