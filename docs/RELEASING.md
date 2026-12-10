# Releasing Speechie

This guide describes how to cut a tagged release of Speechie, configure optional code-signing secrets, verify build checksums, and submit updates to downstream distribution channels (F-Droid, Google Play, Homebrew, and Winget).

---

## 1. Pre-Release Checklist

Before tagging a release:

1. Ensure `CI` (`.github/workflows/ci.yml`) is green on `main` (`native-core`, `flutter-test`, and `linux-build-check`).
2. Bump the semantic version and build number in `pubspec.yaml`:
   ```yaml
   version: 1.0.0+1
   ```
   - `1.0.0` is used as `versionName` / `CFBundleShortVersionString` / Windows file version.
   - `+1` is incremented monotonically for Android `versionCode` and App Store / Play Store uploads.
3. Add a matching `<release version="X.Y.Z" date="YYYY-MM-DD">` entry in `packaging/linux/org.speechie.speechie.metainfo.xml`.
4. Commit and merge the version bump PR to `main`.

---

## 2. Cutting a Tagged Release

Speechie's release pipeline (`.github/workflows/release.yml`) triggers automatically on any pushed Git tag matching `v*`:

```bash
git checkout main
git pull --ff-only
git tag v1.0.0
git push --tags
```

For pre-releases (e.g., `v1.0.0-rc.1`), tags containing a hyphen (`-`) are automatically marked as **Pre-release** on GitHub Releases.

### Manual Dry-Runs (`workflow_dispatch`)

You can also trigger `.github/workflows/release.yml` manually from the **Actions → Release → Run workflow** button without creating a GitHub Release:

| Input | Default | Description |
| --- | --- | --- |
| `enable_ai_engines` | `true` | Builds `whisper.cpp`, `llama.cpp`, and `sherpa-onnx` native AI backends. Set to `false` for fast packaging smoke tests. |
| `enable_cuda` | `false` | Enables the CUDA GPU backend (`-DSPEECHIE_ENABLE_CUDA=ON`) on Windows/Linux runners with the CUDA toolkit installed. |

Manual runs upload all platform artifacts and the merged `SHA256SUMS.txt` as workflow artifacts without publishing a public release.

---

## 3. Published Artifacts & Integrity Verification

The `publish-release` job collects outputs from all 4 platform builders, merges and verifies `SHA256SUMS.txt`, and publishes a GitHub Release with auto-generated release notes:

| Platform | Artifact(s) | Notes |
| --- | --- | --- |
| **Android** | `speechie-android-arm64-v8a.apk`, `speechie-android-armeabi-v7a.apk`, `speechie-android-x86_64.apk`, `speechie-android.aab` | Split-per-ABI APKs + Play Store App Bundle |
| **Linux (x64)** | `speechie-linux-x64.tar.gz`, `speechie-linux-x64.AppImage` | Portable archive + AppImage bundled with desktop entry & AppStream metainfo |
| **Windows (x64)** | `speechie-windows-x64.zip` | Portable x64 bundle with Vulkan (and optional CUDA) backend |
| **macOS** | `speechie-macos-universal.dmg` | Universal binary DMG with Metal acceleration |
| **Checksums** | `*.sha256`, `SHA256SUMS.txt` | Per-file and unified SHA-256 manifests |

Users and packagers can verify downloaded files locally:

```bash
sha256sum -c --ignore-missing SHA256SUMS.txt
```

---

## 4. Optional Code-Signing Secrets

All release jobs succeed out of the box without secrets (producing unsigned/ad-hoc signed artifacts suitable for testing and open-source distribution). To publish production-signed binaries, configure the following repository or environment secrets under **Settings → Secrets and variables → Actions**.

### Android (Keystore Signing)

When all four secrets are set, `build-android` automatically aligns and signs all split APKs with `apksigner` and signs `speechie-android.aab` with `jarsigner`:

| Secret | Description |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded PKCS12/JKS keystore file (`base64 -w 0 release.jks`) |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password (`-storepass`) |
| `ANDROID_KEY_ALIAS` | Key alias inside the keystore |
| `ANDROID_KEY_PASSWORD` | Key password (`-keypass`) |

Generating a new Android upload keystore:

```bash
keytool -genkeypair -v \
  -keystore speechie-release.jks \
  -storetype PKCS12 \
  -keyalg RSA -keysize 4096 \
  -validity 10000 \
  -alias speechie
base64 -w 0 speechie-release.jks
```

### macOS (Developer ID & Notarization — Optional)

By default, `build-macos` applies an ad-hoc signature (`codesign --force --deep --sign -`). To eliminate Gatekeeper warnings for end users, enroll in the Apple Developer Program and configure:

| Secret | Description |
| --- | --- |
| `MACOS_CERTIFICATE_BASE64` | Base64-encoded `.p12` Developer ID Application certificate |
| `MACOS_CERTIFICATE_PASSWORD` | Export password for the `.p12` certificate |
| `MACOS_SIGNING_IDENTITY` | Signing identity string (e.g., `Developer ID Application: ... (TEAMID)`) |
| `APPLE_ID` | Apple ID email used with `xcrun notarytool submit` |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password for notarization |
| `APPLE_TEAM_ID` | 10-character Apple Developer Team ID |

After signing `Speechie.app` with `--options runtime`, notarize `speechie-macos-universal.dmg` via `xcrun notarytool submit --wait` and staple with `xcrun stapler staple`.

### Windows (Authenticode — Optional)

To avoid Windows SmartScreen warnings, sign `speechie.exe` and bundled DLLs prior to zipping using either:

- **Azure Trusted Signing** (recommended for individual/OSS maintainers) via `azure/trusted-signing-action`, or
- A classic EV/OV code-signing certificate stored as `WINDOWS_CERT_BASE64` and `WINDOWS_CERT_PASSWORD` and applied with `signtool sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256`.

---

## 5. Submitting Updates to Distribution Channels

### F-Droid

F-Droid builds Speechie directly from source tags with zero proprietary dependencies and no AntiFeatures.

1. Use `packaging/fdroid/org.speechie.speechie.yml` as the starting recipe.
2. Fork [gitlab.com/fdroid/fdroiddata](https://gitlab.com/fdroid/fdroiddata) and add/update `metadata/org.speechie.speechie.yml` with the new `versionName`, `versionCode`, `commit` tag (`vX.Y.Z`), and pinned Flutter `srclibs` version.
3. Verify locally with `fdroid lint org.speechie.speechie` and `fdroid build -v -l org.speechie.speechie`.
4. Open a Merge Request against `fdroiddata`. Subsequent releases matching `^v[0-9]+\.[0-9]+\.[0-9]+$` are detected automatically via `AutoUpdateMode`.

### Google Play

1. Ensure the 4 `ANDROID_*` signing secrets are configured so `speechie-android.aab` is signed with your upload key.
2. Download `speechie-android.aab` from the GitHub Release and verify its hash against `SHA256SUMS.txt`.
3. Upload `speechie-android.aab` in **Google Play Console → Production (or Testing) → Create new release**.
4. In **App content → Data safety**, declare that Speechie collects and shares **no user data** (all audio and AI processing is strictly on-device).

### Homebrew (macOS)

1. Copy the SHA-256 hash of `speechie-macos-universal.dmg` from `SHA256SUMS.txt`.
2. Update `version` and `sha256` in `packaging/homebrew/speechie.rb`.
3. Validate locally on macOS:
   ```bash
   brew audit --cask --strict packaging/homebrew/speechie.rb
   brew style packaging/homebrew/speechie.rb
   ```
4. Submit a pull request updating `Casks/s/speechie.rb` in [Homebrew/homebrew-cask](https://github.com/Homebrew/homebrew-cask) (or publish to your own tap `homebrew-speechie`).

### Winget (Windows)

1. Copy the SHA-256 hash of `speechie-windows-x64.zip` from `SHA256SUMS.txt`.
2. Update `PackageVersion`, `ReleaseNotesUrl`, `InstallerUrl`, and `InstallerSha256` in `packaging/winget/Speechie.Speechie.yaml`.
3. Validate on Windows:
   ```powershell
   winget validate --manifest packaging\winget\Speechie.Speechie.yaml
   ```
4. Submit to [microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs) using `wingetcreate`:
   ```powershell
   wingetcreate update Speechie.Speechie `
     --version 1.0.0 `
     --urls https://github.com/iburgerogt013/speechie/releases/download/v1.0.0/speechie-windows-x64.zip `
     --submit
   ```

### Linux Metadata Validation

Before releasing, you can validate the Linux desktop entry and AppStream metainfo locally:

```bash
desktop-file-validate packaging/linux/speechie.desktop
appstreamcli validate --pedantic packaging/linux/org.speechie.speechie.metainfo.xml
```
