import Darwin
import Foundation
import SystemConfiguration

extension VpnManager {
    // MARK: - Crash Recovery & System Proxy Backup / Apply / Rollback

    func recoverStaleState() {
        queue.async { [weak self] in
            guard let self else { return }
            self.cleanupStaleProxyProcessSync()
            if let err = self.restoreProxyIfNeededSync() {
                DispatchQueue.main.async {
                    self.lastError = "Recovered stale proxy failed: \(err)"
                }
            }
            self.syncTunDaemonState(onRecovery: true)
        }
    }

    func syncTunDaemonState(onRecovery: Bool = false) {
        let ver = VpnDaemonClient.version()
        guard let ver, ver > 0 else {
            self.tunActive = false
            DispatchQueue.main.async {
                self.tunHelperInstalled = false
                self.tunHelperVersion = 0
            }
            return
        }
        let status = try? VpnDaemonClient.status()
        let running = status?.running ?? false
        let dnsBackupPending = status?.dnsBackup ?? false
        self.tunActive = running
        DispatchQueue.main.async {
            self.tunHelperInstalled = true
            self.tunHelperVersion = ver
            if onRecovery {
                if running {
                    self.transport = .tun
                    if let svc = status?.service, !svc.isEmpty {
                        self.activeService = svc
                    }
                    if let iface = status?.iface, !iface.isEmpty {
                        self.activeInterface = iface
                    }
                    self.connected = true
                    self.lastError = nil
                    self.probeConnection(reportErrors: false)
                } else if dnsBackupPending {
                    self.lastError = "Previous TUN DNS backup is pending recovery. Click Disconnect to retry."
                }
            }
        }
    }

    func backupAndApplyProxySync(service: String, bypass: [String]) -> String? {
        if !FileManager.default.fileExists(atPath: backupURL.path) {
            let web = VpnProxyParser.parseEndpoint(runSync("/usr/sbin/networksetup", ["-getwebproxy", service]).stdout)
            let sec = VpnProxyParser.parseEndpoint(runSync("/usr/sbin/networksetup", ["-getsecurewebproxy", service]).stdout)
            let socks = VpnProxyParser.parseEndpoint(runSync("/usr/sbin/networksetup", ["-getsocksfirewallproxy", service]).stdout)
            let bp = VpnProxyParser.parseBypassDomains(runSync("/usr/sbin/networksetup", ["-getproxybypassdomains", service]).stdout)

            // Never record our own local proxy ports as the rollback baseline.
            let isOwnWeb = web.server == "127.0.0.1" && web.port == httpPort
            let isOwnSec = sec.server == "127.0.0.1" && sec.port == httpPort
            let isOwnSocks = socks.server == "127.0.0.1" && socks.port == socksPort
            let snap = VpnProxySnapshot(
                service: service,
                web: isOwnWeb ? VpnProxyEndpoint(enabled: false, server: "", port: 0) : web,
                secureWeb: isOwnSec ? VpnProxyEndpoint(enabled: false, server: "", port: 0) : sec,
                socks: isOwnSocks ? VpnProxyEndpoint(enabled: false, server: "", port: 0) : socks,
                bypassDomains: (isOwnWeb || isOwnSec || isOwnSocks) ? [] : bp
            )
            do {
                let data = try JSONEncoder().encode(snap)
                try writePrivate(data, to: backupURL)
            } catch {
                return "Cannot persist proxy backup: \(error.localizedDescription)"
            }
        }

        let cleanBypass = bypass.isEmpty ? ["Empty"] : bypass
        let cmds: [[String]] = [
            ["-setwebproxy", service, "127.0.0.1", "\(httpPort)"],
            ["-setsecurewebproxy", service, "127.0.0.1", "\(httpPort)"],
            ["-setsocksfirewallproxy", service, "127.0.0.1", "\(socksPort)"],
            ["-setproxybypassdomains", service] + cleanBypass,
            ["-setwebproxystate", service, "on"],
            ["-setsecurewebproxystate", service, "on"],
            ["-setsocksfirewallproxystate", service, "on"]
        ]
        for args in cmds {
            let r = runSync("/usr/sbin/networksetup", args)
            if r.code != 0 {
                _ = restoreProxyIfNeededSync()
                let msg = Self.lastNonEmptyLine(r.stderr.isEmpty ? r.stdout : r.stderr)
                return msg.isEmpty ? "networksetup failed (\(args.first ?? ""))." : msg
            }
        }
        return nil
    }

    /// Returns `nil` on success (or no backup present), or an error string keeping `backupURL` intact for retry.
    func restoreProxyIfNeededSync() -> String? {
        guard FileManager.default.fileExists(atPath: backupURL.path) else { return nil }
        guard let data = try? Data(contentsOf: backupURL),
              let snap = try? JSONDecoder().decode(VpnProxySnapshot.self, from: data) else {
            return "Unreadable proxy backup file."
        }
        let s = snap.service
        var cmds: [[String]] = []
        if !snap.web.server.isEmpty && snap.web.port > 0 {
            cmds.append(["-setwebproxy", s, snap.web.server, "\(snap.web.port)"])
        }
        cmds.append(["-setwebproxystate", s, snap.web.enabled ? "on" : "off"])

        if !snap.secureWeb.server.isEmpty && snap.secureWeb.port > 0 {
            cmds.append(["-setsecurewebproxy", s, snap.secureWeb.server, "\(snap.secureWeb.port)"])
        }
        cmds.append(["-setsecurewebproxystate", s, snap.secureWeb.enabled ? "on" : "off"])

        if !snap.socks.server.isEmpty && snap.socks.port > 0 {
            cmds.append(["-setsocksfirewallproxy", s, snap.socks.server, "\(snap.socks.port)"])
        }
        cmds.append(["-setsocksfirewallproxystate", s, snap.socks.enabled ? "on" : "off"])

        let restoreBypass = snap.bypassDomains.isEmpty ? ["Empty"] : snap.bypassDomains
        cmds.append(["-setproxybypassdomains", s] + restoreBypass)

        for args in cmds {
            let r = runSync("/usr/sbin/networksetup", args)
            if r.code != 0 {
                let msg = Self.lastNonEmptyLine(r.stderr.isEmpty ? r.stdout : r.stderr)
                return msg.isEmpty ? "networksetup \(args.first ?? "") failed (\(r.code))." : msg
            }
        }
        try? FileManager.default.removeItem(at: backupURL)
        return nil
    }

    // MARK: - Network Interface Detection

    func detectNetworkContext() {
        queue.async { [weak self] in
            _ = self?.detectNetworkContextSync()
        }
    }

    @discardableResult
    func detectNetworkContextSync() -> (interface: String?, service: String) {
        let netstat = runSync("/usr/sbin/netstat", ["-rn", "-f", "inet"]).stdout
        let iface = Self.detectPhysicalInterface(netstatOutput: netstat)
        let conflict = Self.detectConflictingTunInterface(netstatOutput: netstat, excludingTun: tunName)
        let svc = Self.serviceName(forDevice: iface, hardwarePortsOutput: runSync("/usr/sbin/networksetup", ["-listallhardwareports"]).stdout) ?? "Wi-Fi"
        DispatchQueue.main.async {
            self.activeInterface = iface
            self.activeService = svc
            self.conflictingTun = conflict
        }
        return (iface, svc)
    }

    func resolveUpstreamDNSSync(interface: String?, service: String) -> String {
        var candidates = Self.dynamicStoreDNSServers(forInterface: interface)
        let nsOut = runSync("/usr/sbin/networksetup", ["-getdnsservers", service]).stdout
        candidates.append(contentsOf: VpnDnsParser.parseServers(nsOut))
        return VpnDnsParser.selectUpstreamServer(from: candidates, fallback: VpnDnsParser.defaultFallbackIP)
    }

    static func dynamicStoreDNSServers(forInterface iface: String?) -> [String] {
        guard let iface, !iface.isEmpty,
              let store = SCDynamicStoreCreate(nil, "com.lov3u.sino.vpn" as CFString, nil, nil),
              let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] else {
            return []
        }
        var out: [String] = []
        for key in keys {
            guard let ipv4Dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  let dev = ipv4Dict["InterfaceName"] as? String,
                  dev == iface else {
                continue
            }
            let dnsKey = key.replacingOccurrences(of: "/IPv4", with: "/DNS")
            if let dnsDict = SCDynamicStoreCopyValue(store, dnsKey as CFString) as? [String: Any],
               let addrs = dnsDict["ServerAddresses"] as? [String] {
                out.append(contentsOf: addrs)
            }
        }
        return out
    }

    static func detectConflictingTunInterface(netstatOutput: String, excludingTun: String) -> String? {
        for line in netstatOutput.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard cols.count >= 4 else { continue }
            let dest = cols[0]
            guard dest == "default" || dest == "0/1" || dest == "128.0/1" || dest == "0.0.0.0/1" || dest == "128.0.0.0/1" else { continue }
            let iface = cols[3]
            if iface.hasPrefix("utun") && iface != excludingTun {
                return iface
            }
        }
        return nil
    }

    static func detectPhysicalInterface(netstatOutput: String) -> String? {
        for line in netstatOutput.components(separatedBy: .newlines) {
            let cols = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard cols.count >= 4, cols[0] == "default" else { continue }
            let iface = cols[3]
            if iface.hasPrefix("utun") || iface.hasPrefix("lo") || iface.hasPrefix("ppp") || iface.hasPrefix("ipsec") {
                continue
            }
            if VpnConfigBuilder.isValidInterfaceName(iface) {
                return iface
            }
        }
        return nil
    }

    static func serviceName(forDevice device: String?, hardwarePortsOutput: String) -> String? {
        guard let device, !device.isEmpty else { return nil }
        var currentPort: String?
        for line in hardwarePortsOutput.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Hardware Port:") {
                currentPort = trimmed.replacingOccurrences(of: "Hardware Port:", with: "").trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("Device:") {
                let dev = trimmed.replacingOccurrences(of: "Device:", with: "").trimmingCharacters(in: .whitespaces)
                if dev == device { return currentPort }
            }
        }
        return nil
    }

    // MARK: - Helpers

    func waitForLocalPort(_ port: Int, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if stopping { return false }
            if isPortOpen(port) { return true }
            if let p = proc, !p.isRunning { return false }
            usleep(100_000)
        }
        return false
    }

    func isPortOpen(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr)
        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    func readLogTail(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return Self.lastNonEmptyLine(text)
    }

    static func lastNonEmptyLine(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty } ?? ""
    }

    func runSync(_ path: String, _ args: [String], env: [String: String]? = nil) -> (code: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let env { p.environment = env }
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            var outData = Data()
            var errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.wait()
            p.waitUntilExit()
            return (
                p.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}
