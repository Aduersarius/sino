# 015 — Built-in VPN Client (External Xray Core)

## Context
Sino already monitors network interfaces, public IP, and Wi-Fi details. Adding an optional, App-Store-free VPN module gives one-click `VLESS + Reality` (`TCP/Vision`, `gRPC`, `XHTTP`, `WS`, `HTTPUpgrade`) control with split tunneling and guaranteed system-proxy rollback—without bloating `Sino.app` or requiring a paid Apple Developer ID (`NEPacketTunnelProvider`).

## Decisions
1. **External core binary (outside app bundle):**
   - `Sino.app` stays ~6.0 MB with zero embedded proxy binaries.
   - `xray`, `geoip.dat`, and `geosite.dat` live in `~/Library/Application Support/Sino/bin/`.
   - Spawned with `GODEBUG=multipathtcp=0` and `XRAY_LOCATION_ASSET=<binDir>`.
2. **Strict public-repo hygiene:**
   - Source code contains **no** personal domains, server IPs, subscription URLs, UUIDs, or Reality keys.
   - User-specific routing rules live in untracked `~/Library/Application Support/Sino/vpn-rules.json` (`0600`).
   - Subscription URL and cached node list live in `~/Library/Application Support/Sino/vpn-state.json` (`0600`).
   - Non-secret UI preferences (`enabled`, `mode`, `transportMode`, `selectedNodeId`, `applySystemProxy`) live in `UserDefaults`.
   - `vpnEnabled` defaults to `false` so existing Sino users see zero visual change unless they enable VPN in Settings.
3. **Two transport modes:**
   - **`proxy` (default, zero root):** Xray listens on `127.0.0.1:20808` (SOCKS5) and `127.0.0.1:20809` (HTTP). Optionally configures active macOS service proxy via `networksetup`, saving prior state to `vpn-proxy-backup.json` (`0600`). Rollback runs synchronously on stop, quit (`willTerminateNotification`), and next-launch recovery if a stale backup exists with no running child.
   - **`tun` (opt-in, admin prompt):** Uses Xray native macOS `protocol: "tun"` (`utun42`, `198.19.250.1/30` to avoid colliding with `10.0.0.0/8` / `100.64.0.0/10` corp overlays), `autoSystemRoutingTable`, and `autoOutboundsInterface` pointing at the primary physical interface. Launched via `osascript` admin elevation because macOS `utun` requires root without `NEPacketTunnelProvider`.
4. **Routing precedence & DNS:**
   - `priorityDirectDomains` / `priorityDirectIPs`, active node host/IP, and subscription host -> `direct` (prevents loops and beats parent wildcard proxy rules).
   - `bittorrent` & SMTP (`25,465,587`) -> `block` (configurable).
   - `smart` mode: `proxyDomains`/`proxyIPs` -> `proxy`, `directDomains`/`directIPs` -> `direct`, fallback -> `proxy`.
   - `global` mode: private/LAN/`100.64.0.0/10` -> `direct`, fallback -> `proxy`.
   - `direct` mode: all -> `direct`.
   - `proxy` outbound can bind `sockopt.interface` to the physical interface (e.g. `en0`) so encrypted tunnel traffic bypasses corporate `utun*` overlays; `direct` outbound leaves interface unbound so split-tunneled corporate routes still use `utun*`.
   - DoH servers (`9.9.9.9` + `dns.google`) are routed through `proxy` in `smart`/`global`; `directDomains` use `localhost` system DNS for corporate split DNS compatibility.

## Modules
- `Sources/VpnCore.swift`: Pure Foundation types, `vless://` parser, base64/plain subscription decoder, `VpnRules`, `VpnProxySnapshot`, and `VpnConfigBuilder`.
- `Tests/VpnCoreTests.swift`: Standalone unit test suite compiled and run by `./tests.sh`.
- `Sources/VpnManager.swift`: Process lifecycle, subscription refresh, config validation (`xray run -test`), `networksetup` backup/apply/restore, exit-IP & latency probe, TUN elevation.
- `Sources/VpnViews.swift`: `VpnNetStatusStrip`, `VpnDetailCard`, and `VpnSettingsView`.
- `Sources/SinoApp.swift`: `VpnManager.shared` termination hook, optional 1-line status on the `NETWORK` card when enabled, and `netSection("vpn")` detail card.
- `Sources/Settings.swift`: `vpn` sidebar page and `Prefs` keys + `"vpn"` entry in `sideSections["net"]`.
- `build.sh`: Adds `Sources/VpnCore.swift`, `Sources/VpnManager.swift`, and `Sources/VpnViews.swift` to `swiftc`.
