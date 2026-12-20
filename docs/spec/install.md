# Install, update, and MDM setup

Settled in [issue #11](https://github.com/MaxAnderson95/macos-enterprise-sso-bridge/issues/11) under a standing constraint: no extension stores, no enterprise policies, no automatic extension installation. The Bridge's package is the one signed artifact: releases sign it with Developer ID and Apple notarizes it. This is a personal tool with one rollout target, and the steps live in the README. The supporting research is in `docs/research/extension-distribution.md`.

## Identifiers

| Thing | Value |
| --- | --- |
| Bundle ID | `tech.maxanderson.enterprise-sso-bridge` |
| Native-messaging host name | `tech.maxanderson.enterprise_sso_bridge` |
| Gecko add-on ID | `enterprise-sso-bridge@maxanderson.tech` |
| Chromium extension ID | Derived from the `key` field committed in `manifest.chromium.json` |

The host name deliberately differs from the bundle ID, because both engines reject hyphens: Chromium enforces `[a-z0-9._]` (`native_messaging_host_manifest.cc:22-40`) and Gecko enforces `^\w+(\.\w+)*$` in its `native_manifest.json` schema.

Both extension IDs are contracts with the native-messaging manifests, which name them in `allowed_origins` and `allowed_extensions` respectively.

## The package

A payload-only `.pkg` with no postinstall script, installing exactly three things:

- `/Applications/Enterprise SSO Bridge.app`
- `/Library/Application Support/Chromium/NativeMessagingHosts/tech.maxanderson.enterprise_sso_bridge.json`
- `/Library/Application Support/Mozilla/NativeMessagingHosts/tech.maxanderson.enterprise_sso_bridge.json`

Both manifest directories are root-writable and system-wide, so no postinstall script, no console-user resolution, and no per-user placement is needed.

A release signs the package with the Developer ID Installer identity and the app inside it with the Developer ID Application identity and hardened runtime, then notarizes and staples the package, so Gatekeeper opens it without a warning. Both identities come from one `.p12`. A local build has an ad-hoc signed app inside an unsigned package.

Helium's system-wide Chromium path is the unbranded literal `/Library/Application Support/Chromium/NativeMessagingHosts`, not a product-name-derived path (`chrome/common/chrome_paths.cc:453-478`). Its `scan-chrome-native-messaging-hosts.patch` adds two Google Chrome fallback directories to the search order; v1 does not write to them. A branded Chromium joining the Allowed browser set later would add that path.

Ardia reads the same unbranded system-wide directory. Its engine is unbranded Chromium 155 and leaves `chrome_paths.cc` unpatched, and its own feature-parity notes name `<user data dir>/NativeMessagingHosts` and `/Library/Application Support/Chromium/NativeMessagingHosts` as the two places `connectNative` looks (`mantrakp04/ardia@v0.2.39:docs/dia-feature-parity.md:507`). Ardia's `ACNativeMessaging.mm` writes password-manager manifests into the user-level directory at launch but only touches names it manages, so it leaves the Bridge's alone.

## Ardia's user data directory

Ardia is a React Native shell that hosts Chromium's framework in its own main process. `ArdiaCoreHost.mm` passes `--user-data-dir` pointing at `~/Library/Application Support/com.ardia.browser/Chromium`, or at `$ARDIA_DATA_DIR/Chromium` for an isolated instance (`mantrakp04/ardia@v0.2.39:packages/ardiacore/ios/ArdiaCoreHost.mm:75-78`, `:535-547`), and `ac_main_delegate.cc` overrides `DIR_USER_DATA` with it. Chromium derives `DIR_USER_EXTERNAL_EXTENSIONS` as `DIR_USER_DATA` plus `External Extensions` on macOS (`chrome/common/chrome_paths.cc:415-424`), so the external-prefs file and the user-level native-messaging manifest both live under that `Chromium` folder rather than under `com.ardia.browser` itself.

Because Chromium runs in Ardia's main process, the browser process that spawns the Bridge is `/Applications/Ardia.app/Contents/MacOS/Ardia`, signed `com.ardia.browser` by Team U5L5T3NGVV. Ardia's notes record the same parent for password-manager hosts. Its designated requirement is Xcode's default, which also admits a Mac App Store signature for the same bundle identifier.

## Installing the Chromium extension

`install-chromium-extension.sh`, committed to the repo and published as a release asset. It needs no root: it places the downloaded `.crx` under `~/Library/Application Support/`, then writes the external-prefs JSON naming that resolved absolute path with a matching `external_version` into each Chromium browser's user data directory:

- `~/Library/Application Support/net.imput.helium/External Extensions/<extension-id>.json`
- `~/Library/Application Support/com.ardia.browser/Chromium/External Extensions/<extension-id>.json`

It writes both unconditionally. A browser that is not installed never reads its file, and probing for installed apps would add a failure mode without changing what an installed browser sees. Ardia's legacy-data migration decides whether a data directory is in use from `session.json` or `Chromium/Local State` (`mantrakp04/ardia@v0.2.39:packages/sync/ios/Core/LegacyMigration.swift:735`), not from the directory's existence, so the pre-created folder does not disturb Ardia's first launch.

The script exists because that JSON requires an absolute path and JSON has no variable expansion, so a committed file would otherwise hardcode one machine's home directory. It is idempotent, and it is the update path as well as the install path.

A user-level native-messaging registration takes precedence over the system-wide release registration. The script checks each browser's user-level manifest and removes one only when its name and development-build description match the Bridge, its target is an absolute path that no longer exists, and neither the manifest nor the target is a symlink. Other user-level registrations remain in place with a warning.

Helium performs the install at next launch and the user accepts it once. That click is unavoidable: `prompt_for_external_extensions` defaults enabled on macOS, and `ExtensionRegistrar` returns `DISABLE_EXTERNAL_EXTENSION` for any external install that has not been acknowledged. The acceptance UI is `MENU_ALERT`, a three-dot menu item rather than a bubble (`external_install_manager.cc:111-120`).

This was verified empirically against an isolated user-data-dir: a locally packed CRX referenced by an external-prefs JSON installed and unpacked into the profile with `location=2` (`EXTERNAL_PREF`) and `disable_reasons=[8192]`, which is `1 << 13`, `DISABLE_EXTERNAL_EXTENSION` (`extensions/browser/disable_reason.h:42`). That contradicts Google's documentation, which says local-CRX external installs were blocked on macOS in Chrome 44. No such enforcement exists in trunk; the modern equivalent is `InstallVerifier`, which is gated on `GOOGLE_CHROME_BRANDING` and therefore compiled out of Helium (`install_verifier.cc:68-75`).

Ardia 0.2.39 behaves the same way at the engine level: an isolated instance (`ARDIA_DATA_DIR` set to a scratch directory) given the release `.crx` through `External Extensions` unpacked it into `Default/Extensions` with `location=2` and `disable_reasons=[8192]`. Ardia has no Chrome app menu and does not handle Chromium's `GlobalError` menu items, so the three-dot acceptance item never appears. The user turns the extension on from Settings, Extensions instead: that toggle calls `ac_extensions_set_enabled` (`mantrakp04/ardia@v0.2.39:engine/chromium/src/chrome/browser/ardia/ac_extensions.cc:415`), and `ExternalInstallManager::OnExtensionLoaded` treats the resulting load as the acknowledgement (`external_install_manager.cc:220-228`).

## Installing the Gecko extension

Fully manual, no script. Set `xpinstall.signatures.required` to `false` in `about:config`, then `about:addons`, Install Add-on From File, and pick the `.xpi`.

Zen permits this because it builds with `MOZ_REQUIRE_SIGNING` empty, which leaves the pref live and unlocked. The pref stays `false` permanently: restoring signature enforcement while an unsigned add-on is installed would very likely disable it, since `isUsableAddon` rechecks `mustSign && !isCorrectlySigned` and signatures are reverified periodically.

Disk sideloading does not work at all in Zen: `MOZ_ALLOW_ADDON_SIDELOAD` is false in the shipped build, which freezes `AddonSettings.SCOPES_SIDELOAD` to `SCOPE_PROFILE`. The enterprise-policy route was proven to work from the plain user defaults domain with no MDM, but the no-policies constraint excludes it; it also shares a channel with any MDM-authored policy, and `CombinedProvider.mergePolicies` merges at whole-policy-name granularity with the plist provider outranking `policies.json`, so writing `ExtensionSettings` could silently clobber an administrator's entire extension policy.

## Updates

The Bridge updates itself with Sparkle 2, and only in the user-launch window. That window creates the updater and shows the installed version, Check for Updates, the automatic-checks and automatic-installs switches, and a gentle reminder line when a scheduled check found an update while the window was not in focus. A Handoff process never creates the updater: it loads the framework because the executable links it, but it never reads the feed, never shows an update prompt, and so is never delayed or interrupted by one. Scheduled checks therefore happen only when the user opens the window and Sparkle's one-day interval has passed. Quit-and-relaunch lands back in the user-launch window, the only mode it can apply to.

The update is the release's signed, notarized `.pkg`, served as a bare package with `sparkle:installationType="package"` on the appcast enclosure. The payload writes root-owned files under `/Applications` and `/Library`, so Sparkle runs it through Installer as root and asks for an administrator password every time; automatic installs can only download in the background and then ask. The EdDSA key is the one shared by all of Max's Mac apps, held as the `SPARKLE_ED_PRIVATE_KEY` repository secret. The feed is `https://enterprise-sso-bridge.maxanderson.tech/updates/macos/appcast.xml`, published from GitHub Pages and listing only the latest stable release; release candidates never reach it. The feed itself is not signed. Sparkle recommends signing it for package updates, because a signed feed blocks a downgrade to an older signed package.

The extensions do not update themselves. A new extension release means re-running the script and re-installing the `.xpi` through the file picker.

The Bridge shows its version in the user-launch window, which links to the README rather than claiming any install status it cannot verify. Wire-level skew is caught by the protocol's `version` field; a stale-but-compatible pairing is not detected, which is accepted. Because the Bridge now updates on its own and the extensions do not, a Bridge release that bumps the protocol version leaves an older extension answered `unsupported_version` until it is updated by hand.

Homebrew cask is closed on two independent grounds: `brew audit` runs a real Gatekeeper assessment on cask artifacts, and the notability floor for self-submission is 225 stars.

## What the README covers

The GUI install path leads: double-click the notarized package and complete the installer. `sudo installer -pkg ... -target /` appears as a note for anyone who prefers it.

Also covered: enabling private-browsing access for the extension in every browser, and a full uninstall section listing every path, `pkgutil --forget` for the receipt, removal of both extensions, and explicitly restoring `xpinstall.signatures.required` to `true`, since that pref is a security-relevant change that would otherwise outlive the tool.

## MDM setup

One real requirement: the Enterprise SSO extension's `AppAllowList` must include `tech.maxanderson.enterprise-sso-bridge`. Without it the Bridge's `WKWebView` never reaches the platform SSO path and the Handoff is just a second browser.

Nothing else is fleet-deployable by design. Writing fleet instructions for a configuration that deliberately excludes stores and policies would be documenting something that cannot be deployed to a fleet.

## Carried as unverified

Whether restoring `xpinstall.signatures.required` disables the Zen add-on was not tested.
