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

### Release signing

The release workflow fails before building unless all of these are set on the repository:

| Kind | Name | Contents |
| --- | --- | --- |
| secret | `DEVELOPER_ID_P12` | Base64 of one `.p12` holding both the Developer ID Application and the Developer ID Installer identities, each with its private key. The workflow fails if either is missing. |
| secret | `DEVELOPER_ID_P12_PASSWORD` | The `.p12` export password |
| secret | `APP_STORE_CONNECT_API_KEY` | The raw text of the App Store Connect API `.p8` key |
| variable | `APP_STORE_CONNECT_API_KEY_ID` | The key's Key ID |
| variable | `APP_STORE_CONNECT_API_ISSUER_ID` | The Issuer ID |

`CHROMIUM_EXTENSION_KEY` is a separate secret: the private key `tools/pack-crx.mjs` signs the `.crx` with.
