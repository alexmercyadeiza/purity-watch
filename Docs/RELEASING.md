# Releasing Purity Watch

A development signature is not sufficient for public installation. Public DMGs require a Developer ID Application certificate, suitable Developer ID provisioning for both app and system extension, hardened runtime, notarization, and a stapled ticket.

1. Run `swift test` and the Python hosts-installer tests.
2. Set the app version/build and extension build in `project.yml`. Bump the extension build whenever provider/shared code changes: its XPC endpoint is versioned to avoid upgrade collisions.
3. Generate the project with `xcodegen generate`.
4. Create an archive using the Release configuration, your signing team, and Developer ID Application signing. Xcode's Organizer can manage distribution signing and notarization using the signed-in developer account.
5. Export the Developer ID-signed application. Confirm both executable architectures if publishing a universal build.
6. Use `Scripts/package-dmg.sh` to create a signed DMG containing the app, an Applications link, installation instructions, SafeSearch setup files, and licenses.
7. Submit the DMG using `xcrun notarytool submit ... --keychain-profile ... --wait`, then staple and validate it. Keep credentials only in Keychain; never commit them.
8. Verify the DMG signature, ticket, Gatekeeper assessment, mountability and contents. Test a clean install on a separate Mac before claiming broad compatibility.
9. Publish matching source and a prerelease tag, DMG, and SHA-256 checksum. Do not label a development-signed or unnotarized artifact as a normal public installer.

Example archive (use your actual team ID):

```sh
xcodebuild -project PurityWatch.xcodeproj -scheme PurityWatch \
  -configuration Release -destination 'generic/platform=macOS' \
  -archivePath release/PurityWatch.xcarchive \
  DEVELOPMENT_TEAM=YOURTEAMID CODE_SIGN_IDENTITY='Developer ID Application' \
  -allowProvisioningUpdates archive
```

Export/notarization may require the team's Account Holder to create or authorize Developer ID signing. Never revoke existing certificates as a shortcut.

Package an already-exported distribution app:

```sh
Scripts/package-dmg.sh release/export/PurityWatch.app \
  'Developer ID Application: Your Organization (YOURTEAMID)' \
  dist/PurityWatch-0.4.0.dmg
xcrun notarytool submit dist/PurityWatch-0.4.0.dmg \
  --keychain-profile YOUR_NOTARY_PROFILE --wait
xcrun stapler staple dist/PurityWatch-0.4.0.dmg
xcrun stapler validate dist/PurityWatch-0.4.0.dmg
spctl --assess --type open --context context:primary-signature -vv dist/PurityWatch-0.4.0.dmg
shasum -a 256 dist/PurityWatch-0.4.0.dmg > dist/SHA256SUMS
```

The separately installed SafeSearch hosts block is not removed by PIN pause or dragging the app to Trash. Include these instructions in every release. The Python setup dependency is a known first-release installation limitation.
