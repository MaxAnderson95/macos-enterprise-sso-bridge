#!/bin/bash
# Build "Enterprise SSO Bridge.app" into dist/ from the Swift package, embed
# Sparkle.framework, and sign it with CODESIGN_IDENTITY, or ad-hoc when that is unset.
# APP_VERSION (default 0.0.0) becomes CFBundleShortVersionString; CFBundleVersion is the
# UTC build time.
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
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"

executable="$app/Contents/MacOS/enterprise-sso-bridge"
cp "$repo_root/bridge/.build/release/enterprise-sso-bridge" "$executable"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
cp -R "$repo_root/bridge/.build/release/Sparkle.framework" "$sparkle"
# Sparkle only needs its XPC services in sandboxed apps.
rm -rf "$sparkle/Versions/B/XPCServices" "$sparkle/XPCServices"
# SwiftPM links with @loader_path only, which finds nothing from Contents/MacOS.
load_commands="$(otool -l "$executable")"
if [[ "$load_commands" != *"path @executable_path/../Frameworks "* ]]; then
	install_name_tool -add_rpath @executable_path/../Frameworks "$executable"
fi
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
# Inside out: Sparkle's helpers, then the framework, then the app. --deep would sign them
# all alike.
"${sign[@]}" "$sparkle/Versions/B/Autoupdate"
"${sign[@]}" "$sparkle/Versions/B/Updater.app"
"${sign[@]}" "$sparkle"
# Library validation only loads a framework signed with the app's own Team ID, and an
# ad-hoc signature has none, so an ad-hoc app would fail in dyld before main. A release
# signs both with the Developer ID and keeps library validation.
app_sign=("${sign[@]}")
[[ "$identity" != - ]] || app_sign+=(--entitlements "$repo_root/packaging/ad-hoc.entitlements")
"${app_sign[@]}" "$app"
codesign --verify --strict "$app"

echo "built $app ($version, build $build)"
