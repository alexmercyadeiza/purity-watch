# Security and limitations

Purity Watch is an early macOS filtering project, not an administrator-proof or complete content classifier. Do not rely on it as the sole safeguard on a device requiring managed enforcement.

The provider inspects hostnames, TLS ClientHello SNI, and HTTP Host/CONNECT headers. It does not decrypt traffic or classify images. Unknown domains, encrypted destination metadata, tunnels, proxies, previously allowed connections, and cached content can escape coverage. Some entire mixed-content services are intentionally blocked.

PIN verification and retry limits reside in the system extension's root sandbox. A PIN pause keeps the provider installed and updates running. An administrator or someone controlling the developer signing identity can still change the system. MDM enrollment and policies are required for stronger removal resistance.

For a vulnerability, use GitHub's private vulnerability reporting if enabled, or contact the maintainer privately through the GitHub profile. Please do not include passwords, PIN records, browsing history or signing credentials in public issues.
