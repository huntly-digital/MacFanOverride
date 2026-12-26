# Releasing

For maintainers.

1. In `CHANGELOG.md`, turn **Unreleased** into `## [1.2.3] - YYYY-MM-DD`. The release notes are this section.
2. If the helper changed, raise its `CURRENT_PROJECT_VERSION`; the app replaces an older helper by that number. Raise the app's own as well.
3. Push `main`, wait for CI, then tag it:

   ```bash
   git tag v1.2.3 && git push origin v1.2.3
   ```

4. The [release workflow](../.github/workflows/release.yml) makes a draft release. The app's version comes from the tag. Open the `.dmg` from the draft, drag the app to Applications and check that it opens and controls the fans.
5. Publish the draft on GitHub.
6. In [`huntly-digital/homebrew-tap`](https://github.com/huntly-digital/homebrew-tap), set the new `version` and `sha256` in `Casks/macfanoverride.rb`. The sum is in the release's `.sha256` file.

## Signing

The workflow attaches a signed and notarized app, as a `.dmg` and a `.zip`, when these repository secrets exist. Without them the release has notes and source only.

| Secret | Value |
|---|---|
| `MACOS_SIGN_P12` | Developer ID Application certificate with its key, exported as `.p12`, in Base64 |
| `MACOS_SIGN_PASSWORD` | Password of the `.p12` |
| `MACOS_NOTARY_KEY` | App Store Connect API key (`.p8`), in Base64 |
| `MACOS_NOTARY_KEY_ID` | ID of that key |
| `MACOS_NOTARY_ISSUER_ID` | Issuer ID of the App Store Connect team |

An Apple Development certificate is not enough: Gatekeeper blocks such an app on other Macs.

## Disk image

[`packaging/make-dmg.sh`](../packaging/make-dmg.sh) packs the app with a link to Applications. `packaging/window-layout` is the `.DS_Store` of the opened window: its size, the icon places and the link to `background.tiff`. To change it, arrange the window of a writable copy of the image in Finder and copy its `.DS_Store` back.
