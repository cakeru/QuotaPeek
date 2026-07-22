# Homebrew release preparation

QuotaPeek is a native macOS application, so it is distributed as a Homebrew Cask rather than a source-built formula.

## Prerequisites

1. Make this repository public so GitHub release assets can be downloaded without authentication.
2. Obtain an Apple Developer ID Application certificate and notarization credentials.
3. Add these GitHub Actions secrets:
   - `DEVELOPER_ID_APPLICATION_P12_BASE64`
   - `DEVELOPER_ID_APPLICATION_P12_PASSWORD`
   - `DEVELOPER_ID_APPLICATION_IDENTITY`
   - `APPLE_ID`
   - `APPLE_TEAM_ID`
   - `APPLE_APP_PASSWORD`

The release workflow intentionally fails when any credential is absent. Homebrew-distributed macOS applications must work with Gatekeeper enabled, so the workflow will not publish an ad-hoc-signed build.

## Create a release

Update `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`, commit the change, then push a matching version tag:

```bash
git tag v0.8.0
git push origin v0.8.0
```

The workflow tests the project, builds a universal Apple Silicon and Intel application, signs and notarizes it, and publishes these release assets:

- `QuotaPeek-0.8.0.zip`
- `QuotaPeek-0.8.0.zip.sha256`
- `quotapeek.rb`

The generated Cask is based on `packaging/homebrew/quotapeek.rb.template` and contains the exact archive checksum.

## Publish through a personal tap

Create a public repository named `cakeru/homebrew-tap`, then place the generated `quotapeek.rb` in its top-level `Casks` directory. Users can install it with:

```bash
brew install --cask cakeru/tap/quotapeek
```

Before publishing the Cask, validate it from the tap checkout:

```bash
brew style Casks/quotapeek.rb
brew audit --cask --new Casks/quotapeek.rb
brew install --cask Casks/quotapeek.rb
brew uninstall --cask quotapeek
```

Submission to the official `homebrew/cask` repository can be considered later, once the project meets Homebrew's notability and public-distribution requirements.
