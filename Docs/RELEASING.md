# Releasing Purity Watch

Public builds require Developer ID signing for the app and system extension, distribution provisioning, hardened runtime, notarization and a stapled ticket. Development signatures alone are not suitable for public installation.

1. Run `swift test` and `python3 -m unittest discover -s Tests -p 'test_*.py'`.
2. Set app/build versions in `project.yml`. Bump the extension build when provider/shared code changes; its XPC endpoint is versioned.
3. Run `xcodegen generate`, archive both architectures, and distribute using an authorized paid Apple Developer team.
4. Verify signatures, distribution entitlements, both architectures, stapling and Gatekeeper before packaging.
5. Publish matching source, a prerelease tag, installer and SHA-256 checksums. Test a clean install on another Mac before claiming broad compatibility.

## Cloud-managed Developer ID signing

Xcode can archive with development provisioning and re-sign for Developer ID distribution through its authenticated developer account. This avoids exporting private keys. The account needs the team's cloud-managed Developer ID permission. Never commit certificates, profiles, account credentials or local export options.

Example optimized universal archive (use your own team ID):

```sh
xcodebuild -project PurityWatch.xcodeproj -scheme PurityWatch \
  -configuration Debug -destination 'generic/platform=macOS' \
  -archivePath release/PurityWatch.xcarchive \
  DEVELOPMENT_TEAM=YOURTEAMID ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule \
  -allowProvisioningUpdates archive
```

The Debug configuration selects development entitlements for archiving. Export must replace them with Developer ID system-extension entitlements. Both targets disable injected debugging entitlements and enable hardened runtime; verify the exported result.

Create an ignored local export plist with `method=developer-id`, `destination=upload`, `signingStyle=automatic`, `teamID=YOURTEAMID` and `stripSwiftSymbols=true`. Submit and, after Apple accepts it, export the notarized application:

```sh
xcodebuild -exportArchive -archivePath release/PurityWatch.xcarchive \
  -exportPath release/upload -exportOptionsPlist ExportOptions.local.plist \
  -allowProvisioningUpdates
xcodebuild -exportNotarizedApp -archivePath release/PurityWatch.xcarchive \
  -exportPath release/notarized
codesign --verify --deep --strict release/notarized/PurityWatch.app
xcrun stapler validate release/notarized/PurityWatch.app
spctl --assess --type execute -vv release/notarized/PurityWatch.app
```

If the command-line exporter cannot see an account that works in Xcode, open the archive in Organizer and choose **Distribute App → Direct Distribution**. Wait for **Ready to distribute**, then export the notarized app. Organizer imports archives into `~/Library/Developer/Xcode/Archives`; use that imported archive for subsequent export commands. The exact signed app under its `Submissions/<submission ID>/` directory can also be copied and stapled with `xcrun stapler staple` after acceptance, followed by the same validation checks.

Upload success alone is not notarization acceptance. Inspect app and extension signatures/entitlements and confirm the distribution has no `get-task-allow` entitlement.

When only cloud signing is available, package the verified, stapled app:

```sh
Scripts/package-dmg.sh release/notarized/PurityWatch.app --notarized-app \
  dist/PurityWatch-0.4.0-beta.1.dmg
```

This mode produces a **DMG containing a Developer ID-signed, notarized and stapled app**. The DMG container is not separately signed or notarized. State this clearly in release notes. Mount the image and assess the contained app again; do not claim a signed-container ticket exists.

## Optional locally signed DMG

With a local Developer ID Application private key, the script can also sign the outer image:

```sh
Scripts/package-dmg.sh release/notarized/PurityWatch.app \
  'Developer ID Application: Your Organization (YOURTEAMID)' \
  dist/PurityWatch-0.4.0.dmg
xcrun notarytool submit dist/PurityWatch-0.4.0.dmg \
  --keychain-profile YOUR_NOTARY_PROFILE --wait
xcrun stapler staple dist/PurityWatch-0.4.0.dmg
xcrun stapler validate dist/PurityWatch-0.4.0.dmg
spctl --assess --type open --context context:primary-signature -vv dist/PurityWatch-0.4.0.dmg
```

For either mode, inspect mounted contents, produce checksums only after finalizing assets, download published assets and compare their hashes. The DMG includes an Applications link, installation instructions, SafeSearch setup and licenses. The separate SafeSearch hosts setup requires Python 3/admin access and persists after PIN pause or app removal; include these instructions in every release.
