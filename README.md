# Purity Watch

A native macOS menu-bar app and system-wide network filter for reducing access to adult websites across browsers.

**Early release:** domain blocking and SafeSearch reduce exposure, but do not classify every image or stop every VPN, proxy, or administrator bypass. macOS 15 or later is required. See [security and limitations](SECURITY.md).

## Features

- Browser-independent filtering using a macOS Network Extension.
- HaGeZi NSFW and OISD NSFW feeds, automatically checked every 24 hours, with validation, deduplication and last-known-good fallback.
- A menu-bar shield that stays running when the dashboard or Dock window closes.
- Visible, individually controllable social/media, search-engine and web-tool blocks. Unlocking requires your PIN; blocking again does not.
- Four-digit PIN verification in the system extension, protected storage, persistent retry limits, and no in-app PIN reset.
- PIN-authorized pause without stopping feed updates. Restarting the filter or Mac resumes blocking.
- Local notifications for completed updates and detected protection disablement.
- SafeSearch routing for supported engines, plus explicit restrictions on selected mixed-content services.

## Install

Download a distribution DMG from [Releases](https://github.com/alexmercyadeiza/purity-watch/releases). Only assets explicitly marked **Developer ID signed and notarized** are intended for installation on other Macs. Development-signed builds are limited to registered testing devices.

1. Open the DMG and drag **PurityWatch.app** to **Applications**. Run the app from Applications, not from the disk image.
2. Choose a four-digit PIN, then activate protection.
3. Approve the network/system extension in macOS and allow notifications and launch at login when prompted.
4. Install SafeSearch routing as described below. Without routing, the filter rejects ordinary connections to managed search endpoints.
5. Confirm the app shows **Protection enabled** and **PIN enforced by background service**.

Upgrading from a development-signed test build may require recreating its saved macOS filter registration. See [installation instructions](Docs/INSTALL.txt); existing PIN and service choices are preserved.

Open **Services** on the dashboard to see every extra restriction. Unlocking YouTube, for example, allows its listed video/image delivery domains while keeping other services and adult-domain rules blocked. Each unlock requires the existing PIN and is saved across app/filter/Mac restarts. **Block** strengthens protection and needs no PIN. Adult and bypass blocks shown under **Always on** are not optional service exceptions. SafeSearch remains enforced for the supported routes.

PW cannot classify individual posts, images or videos inside an unlocked service. Changing a service setting affects new connections; restarting the browser closes existing connections. Corrupt/unreadable service settings revert to blocked behavior and cannot authorize an unlock.

Closing the dashboard keeps the shield running. **Pause** requires your PIN; **Resume** does not. The system extension continues updating feeds while paused. SafeSearch routing remains installed independently of a pause. Connections already allowed during a pause are not forcibly disconnected on resume.

### SafeSearch setup

This early release uses a separately installed hosts-file block. The DMG includes a `SafeSearch` folder with the installer and routing configuration; the same files are in this repository. Python 3 is required for this setup step.

From the repository root:

```sh
python3 Scripts/configure-safe-search.py --preview
sudo python3 Scripts/configure-safe-search.py --apply
```

The installer validates the managed block, refuses conflicting entries, backs up the original hosts file, preserves unrelated entries, and replaces the file atomically. Administrator authentication is handled locally by macOS. Never send your password or PIN to an issue tracker.

Routes apply across browsers for supported engines. The current configuration supports Google Search and Brave Search; other engines and selected mixed-content sites in `Config/restricted-services.txt` are blocked by default and appear in the service manager. `Shared/ServiceCatalog.swift` groups every extra rule into a visible service. The provider validates that the catalog covers the inventory exactly. Hosts endpoint IPs require maintenance if providers change them. SafeSearch can still miss explicit content.

To remove only the SafeSearch hosts block:

```sh
sudo python3 Scripts/configure-safe-search.py --remove
```

This does not remove or disable the filter. For uninstalling the app, first disable its network extension/filter through macOS with administrator authorization. MDM removal resistance is not implemented in this release.

## Build from source

Requires Xcode with Swift 6+, macOS 15+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Unit tests do not require an Apple Developer account.

```sh
swift test
python3 -m unittest discover -s Tests -p 'test_*.py'
xcodegen generate
xcodebuild -project PurityWatch.xcodeproj -scheme PurityWatch \
  -configuration Debug -derivedDataPath build-signed \
  DEVELOPMENT_TEAM=YOURTEAMID -allowProvisioningUpdates build
```

Running the Network Extension requires a paid Apple Developer team with the necessary capabilities and provisioning. Select your team in Xcode, or supply its ten-character team ID as above. Forks should register their own bundle identifiers and update the corresponding references throughout the project. No private certificates or provisioning profiles are included.

`project.yml` is the source of truth for the generated Xcode project. App-to-provider requests authenticate the bundle identifiers and signing team embedded during the build. Debug builds use development Network Extension entitlements; public distribution uses Developer ID system-extension entitlements. See [release instructions](Docs/RELEASING.md).

## Architecture and privacy

The system extension checks socket hostnames and initial outbound TCP TLS ClientHello SNI or HTTP Host/CONNECT headers. It does not decrypt TLS, capture screenshots, inspect image pixels, or keep a browsing-history database. UDP port 443 is blocked to encourage QUIC fallback to inspectable TCP. Other unrecognized traffic is allowed.

Domain rules match exact domains and subdomains with label boundaries. Updates come from fixed HTTPS URLs, are parsed and checked before an atomic policy swap, and retain the previous lists on failure. Local hashes detect cache corruption; upstream feeds are not cryptographically publisher-signed.

The app and extension exchange status and fixed-purpose control requests over mutually authenticated XPC. A PIN pause is verified inside the extension; the app cannot replace an existing service PIN through the interface. Verifiers and lockout state are stored in the root-owned extension sandbox. The plaintext PIN is never persisted. Five failures start a 60-second delay, increasing up to 15 minutes.

Local diagnostic logs contain matching blocked rules and parser failures, but not URL paths or allowed browsing. Feed downloads contact HaGeZi/GitHub and OISD. Notifications are local macOS notifications, not a remote reporting service.

These controls do not outrank an administrator, recovery access, or control of the signing identity. Stronger removal resistance requires an appropriate MDM deployment. The host's protection-health alert is best effort while the menu-bar app is running.

## License and attribution

GPL-3.0; see [LICENSE](LICENSE) and [NOTICE](NOTICE). The bundled HaGeZi and OISD snapshots retain their upstream GPL-3.0 licenses and notices in `ThirdParty/`. The blue shield artwork was generated with an image-generation tool; prompts are in `Design/`.

- [HaGeZi DNS Blocklists](https://github.com/hagezi/dns-blocklists)
- [OISD](https://github.com/sjhgvr/oisd)

Contributions and reproducible bug reports are welcome. Include macOS/app versions and expected behavior, but omit PINs, signing credentials and private browsing information.
