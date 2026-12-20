# macos-enterprise-sso-bridge

## Agent skills

### Issue tracker

Issues live in this repo's GitHub Issues (`MaxAnderson95/macos-enterprise-sso-bridge`), operated through the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage labels are used unchanged (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `CONTEXT.md` at the repo root and ADRs under `docs/adr/`. See `docs/agents/domain.md`.

## Releases

Pushing an annotated `vX.Y.Z` or `vX.Y.Z-rcN` tag (`git tag -a`) runs `.github/workflows/release.yaml`; it rejects lightweight tags and any other tag shape, and publishes an RC as a prerelease. It passes the tag's `X.Y.Z` to the build as `APP_VERSION`, signs the app with the Developer ID Application identity and hardened runtime (`packaging/build-app.sh`), signs the `.pkg` with the Developer ID Installer identity (`packaging/build-pkg.sh`), notarizes and staples the `.pkg`, verifies it with `pkgutil --check-signature`, `spctl --assess --type install`, and `xcrun stapler validate`, then publishes it as `EnterpriseSSOBridge-<tag>-macos-arm64.pkg` with `enterprise-sso-bridge-<X.Y.Z[-rcN]>.crx`, the matching `.xpi`, `install-chromium-extension.sh`, and `SHA256SUMS` covering all four. Local builds and PR CI sign the app ad-hoc and leave the `.pkg` unsigned; only the release workflow reads the signing secrets.

### Sparkle updates

The Bridge updates itself with Sparkle 2.11.0 (a SwiftPM dependency of the executable target only; `bridge/Package.resolved` is committed). Only the user-launch window (`AppDelegate`) creates the `Updater`; the Handoff path must never create one, so a sign-in never checks the feed or shows an update prompt. Keep it that way when touching `main.swift` or `HandoffAppDelegate`.

After notarizing and stapling the `.pkg`, the release signs it with `sign_update` from `bridge/.build/artifacts/sparkle/Sparkle/bin` (matching the linked Sparkle), verifies it, and deletes the key file in a trap. For a stable release only, after publishing it renders the generated notes to HTML with `gh api markdown`, writes `appcast.xml` with `scripts/appcast.sh` (`INSTALLATION_TYPE=package`, because the update is the bare `.pkg` and Sparkle installs it as root after an administrator prompt), uploads it to the release outside `SHA256SUMS`, and runs `gh workflow run pages.yaml --ref main`. Release candidates never reach the feed. Sparkle compares `CFBundleVersion`, which is why it must keep increasing.

`site/` is the static site at `https://enterprise-sso-bridge.maxanderson.tech`, deployed by `.github/workflows/pages.yaml` on pushes to `main` touching `site/` and on dispatch; it adds the latest release's `appcast.xml` at `/updates/macos/appcast.xml`. Its deploy job runs only from `main`, because GitHub Pages serves only `main` deployments and a deployment from a tag reports success while the site keeps the old one.

`packaging/build-app.sh` embeds `Sparkle.framework` in `Contents/Frameworks` without its XPC services, adds the `@executable_path/../Frameworks` rpath when the linker did not, and signs Sparkle's `Versions/B/Autoupdate`, then `Versions/B/Updater.app`, then the framework, then the app. Never sign with `--deep`. An ad-hoc build signs the app with `packaging/ad-hoc.entitlements` (library validation off), because library validation refuses an ad-hoc framework and the app would die in dyld; a release has no entitlements. `packaging/build-pkg.sh` keeps every executable file at 0755, which `Autoupdate` and `Updater` need, and CI checks both in the package payload.

Changing these strands every installed copy on its current version, because each copy polls this feed and verifies updates against this key:

- `SUFeedURL` `https://enterprise-sso-bridge.maxanderson.tech/updates/macos/appcast.xml` and `SUPublicEDKey` in `packaging/Info.plist`. The private half is the `SPARKLE_ED_PRIVATE_KEY` secret, shared by all of Max's Mac apps.

### Release signing

The release workflow fails before building unless all of these are set on the repository:

| Kind | Name | Contents |
| --- | --- | --- |
| secret | `DEVELOPER_ID_P12` | Base64 of one `.p12` holding both the Developer ID Application and the Developer ID Installer identities, each with its private key. The workflow fails if either is missing. |
| secret | `DEVELOPER_ID_P12_PASSWORD` | The `.p12` export password |
| secret | `APP_STORE_CONNECT_API_KEY` | The raw text of the App Store Connect API `.p8` key |
| variable | `APP_STORE_CONNECT_API_KEY_ID` | The key's Key ID |
| variable | `APP_STORE_CONNECT_API_ISSUER_ID` | The Issuer ID |
| secret | `SPARKLE_ED_PRIVATE_KEY` | The Sparkle EdDSA private key, as exported by `generate_keys -x` |

`CHROMIUM_EXTENSION_KEY` is a separate secret: the private key `tools/pack-crx.mjs` signs the `.crx` with.
