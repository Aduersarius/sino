import AppKit
import Combine
import Darwin
import Foundation

final class VpnManager: ObservableObject {
    static let shared = VpnManager()

    let socksPort = 10808
    let httpPort = 10809
    let tunName = "utun42"

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "sino.vpn.enabled") }
    }
    @Published var mode: VpnMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "sino.vpn.mode") }
    }
    @Published var transport: VpnTransportMode {
        didSet { UserDefaults.standard.set(transport.rawValue, forKey: "sino.vpn.transport") }
    }
    @Published var applySystemProxy: Bool {
        didSet { UserDefaults.standard.set(applySystemProxy, forKey: "sino.vpn.applySystemProxy") }
    }
    @Published var selectedNodeId: String {
        didSet { UserDefaults.standard.set(selectedNodeId, forKey: "sino.vpn.selectedNodeId") }
    }

    @Published var subscriptionURL: String = ""
    @Published var nodes: [VpnNode] = []
    @Published var connected = false {
        didSet {
            guard connected != oldValue else { return }
            if connected {
                startProbeTimer()
            } else {
                stopProbeTimer()
            }
        }
    }
    @Published var busy = false
    @Published var refreshingSub = false
    @Published var binaryReady = false
    @Published var binaryVersion = ""
    @Published var hasGeoAssets = false
    @Published var exitIP = "—"
    @Published var latencyMs: Int? = nil
    @Published var activeService = "Wi-Fi"
    @Published var activeInterface: String? = nil
    @Published var lastError: String? = nil
    @Published var rules: VpnRules = .defaultRules
    @Published var rulesDirty = false
    @Published var ruleInput = ""
    @Published var ruleFilter = ""
    @Published var ruleTab: VpnRuleBucket = .proxy
    @Published var ruleError: String? = nil

    // All mutable runtime process state below is accessed strictly on `queue`.
    private let queue = DispatchQueue(label: "com.lov3u.sino.vpn", qos: .userInitiated)
    private var proc: Process?
    private var logHandle: FileHandle?
    private var tunPID: pid_t?
    private var stopping = false
    // Main-thread probe scheduling state.
    private var probeTimer: Timer?
    private var probeInFlight = false

    private struct PersistedState: Codable {
        var subscriptionURL: String
        var nodes: [VpnNode]
    }

    let appSupportDir: URL
    var binDir: URL { appSupportDir.appendingPathComponent("bin", isDirectory: true) }
    var xrayURL: URL { binDir.appendingPathComponent("xray") }
    var geoIPURL: URL { binDir.appendingPathComponent("geoip.dat") }
    var geoSiteURL: URL { binDir.appendingPathComponent("geosite.dat") }
    var rulesURL: URL { appSupportDir.appendingPathComponent("vpn-rules.json") }
    private var stateURL: URL { appSupportDir.appendingPathComponent("vpn-state.json") }
    private var configURL: URL { appSupportDir.appendingPathComponent("vpn-config.json") }
    private var backupURL: URL { appSupportDir.appendingPathComponent("vpn-proxy-backup.json") }
    private var proxyLogURL: URL { appSupportDir.appendingPathComponent("vpn-xray-proxy.log") }
    private var tunLogURL: URL { appSupportDir.appendingPathComponent("vpn-xray-tun.log") }
    private var proxyPidURL: URL { appSupportDir.appendingPathComponent("vpn-proxy.pid") }
    private var tunPidURL: URL { appSupportDir.appendingPathComponent("vpn-tun.pid") }

    var selectedNode: VpnNode? {
        nodes.first { $0.id == selectedNodeId } ?? nodes.first
    }

    var statusText: String {
        if busy { return "Working…" }
        if connected {
            let modeLabel = transport == .tun ? "TUN" : "Proxy"
            if let ms = latencyMs { return "Connected · \(modeLabel) · \(ms) ms" }
            return "Connected · \(modeLabel)"
        }
        return "Disconnected"
    }

    private init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "sino.vpn.enabled") as? Bool ?? false
        mode = VpnMode(rawValue: d.string(forKey: "sino.vpn.mode") ?? "smart") ?? .smart
        transport = VpnTransportMode(rawValue: d.string(forKey: "sino.vpn.transport") ?? "proxy") ?? .proxy
        applySystemProxy = d.object(forKey: "sino.vpn.applySystemProxy") as? Bool ?? true
        selectedNodeId = d.string(forKey: "sino.vpn.selectedNodeId") ?? ""

        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        appSupportDir = base.appendingPathComponent("Sino", isDirectory: true)

        ensureDirectories()
        loadState()
        binaryReady = FileManager.default.isExecutableFile(atPath: xrayURL.path)
        hasGeoAssets = FileManager.default.fileExists(atPath: geoIPURL.path) && FileManager.default.fileExists(atPath: geoSiteURL.path)
        refreshBinaryStatus()
        detectNetworkContext()
        recoverStaleState()
    }

    // MARK: - Files & Setup

    private func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        ensureDirectories()
        try data.write(to: url, options: .atomic)
        chmod(url.path, 0o600)
    }

    private func loadState() {
        if let data = try? Data(contentsOf: stateURL),
           let state = try? JSONDecoder().decode(PersistedState.self, from: data) {
            subscriptionURL = state.subscriptionURL
            nodes = state.nodes
        }
        if selectedNodeId.isEmpty, let first = nodes.first {
            selectedNodeId = first.id
        } else if !nodes.isEmpty, !nodes.contains(where: { $0.id == selectedNodeId }) {
            selectedNodeId = nodes[0].id
        }
        rules = VpnRules.load(from: rulesURL)
    }

    func reloadRules() {
        rules = VpnRules.load(from: rulesURL)
        ruleError = nil
    }

    private func persistRules() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try enc.encode(rules)
            try writePrivate(data, to: rulesURL)
            if connected { rulesDirty = true }
            ruleError = nil
        } catch {
            ruleError = "Failed to save rules: \(error.localizedDescription)"
        }
    }

    func addRuleFromInput() {
        let raw = ruleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard VpnRulesEditor.normalize(raw) != nil else {
            ruleError = "Enter a domain, URL, IP/CIDR, geosite: or geoip: rule."
            return
        }
        var updated = rules
        if VpnRulesEditor.add(raw, to: ruleTab, in: &updated) {
            rules = updated
            ruleInput = ""
            persistRules()
        } else {
            ruleError = "Already exists in \(ruleTab.title)."
        }
    }

    func removeRule(_ entry: VpnRuleEntry) {
        var updated = rules
        VpnRulesEditor.remove(entry, from: &updated)
        rules = updated
        persistRules()
    }

    func setBlockSMTP(_ on: Bool) {
        guard rules.blockSMTP != on else { return }
        rules.blockSMTP = on
        persistRules()
    }

    func setBlockBitTorrent(_ on: Bool) {
        guard rules.blockBitTorrent != on else { return }
        rules.blockBitTorrent = on
        persistRules()
    }

    func applyRules() {
        rulesDirty = false
        if connected { restart() }
    }

    func saveSubscriptionURL(_ url: String) {
        subscriptionURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        saveState()
    }

    private func saveState() {
        let state = PersistedState(subscriptionURL: subscriptionURL, nodes: nodes)
        if let data = try? JSONEncoder().encode(state) {
            try? writePrivate(data, to: stateURL)
        }
    }

    func ensureRulesFileExists() {
        ensureDirectories()
        if !FileManager.default.fileExists(atPath: rulesURL.path) {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(VpnRules.defaultRules) {
                try? writePrivate(data, to: rulesURL)
            }
        }
    }

    func openRulesFile() {
        ensureRulesFileExists()
        NSWorkspace.shared.open(rulesURL)
    }

    func openBinFolder() {
        ensureDirectories()
        NSWorkspace.shared.open(binDir)
    }

    func refreshBinaryStatus() {
        let fm = FileManager.default
        let exe = fm.isExecutableFile(atPath: xrayURL.path)
        let geo = fm.fileExists(atPath: geoIPURL.path) && fm.fileExists(atPath: geoSiteURL.path)
        binaryReady = exe
        hasGeoAssets = geo
        guard exe else {
            binaryVersion = ""
            return
        }
        let path = xrayURL.path
        let env = baseEnv()
        queue.async { [weak self] in
            guard let self else { return }
            let r = self.runSync(path, ["version"], env: env)
            let ver = r.code == 0
                ? (r.stdout.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                : ""
            DispatchQueue.main.async {
                self.binaryVersion = ver
            }
        }
    }

    private func baseEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["GODEBUG"] = "multipathtcp=0"
        env["XRAY_LOCATION_ASSET"] = binDir.path
        return env
    }

    // MARK: - Subscription

    func refreshSubscription(completion: ((Bool) -> Void)? = nil) {
        let rawURL = subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawURL.isEmpty,
              let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            DispatchQueue.main.async {
                self.lastError = "Enter a valid http(s) subscription URL."
                completion?(false)
            }
            return
        }
        guard !refreshingSub else { return }
        DispatchQueue.main.async {
            self.refreshingSub = true
            self.lastError = nil
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 15
        let session = URLSession(configuration: cfg)
        var req = URLRequest(url: url)
        req.setValue("Sino/1.0", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, resp, err in
            defer { session.invalidateAndCancel() }
            guard let self else { return }
            if let err {
                DispatchQueue.main.async {
                    self.refreshingSub = false
                    self.lastError = "Subscription fetch failed: \(err.localizedDescription)"
                    completion?(false)
                }
                return
            }
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                DispatchQueue.main.async {
                    self.refreshingSub = false
                    self.lastError = "Subscription returned HTTP \(http.statusCode)."
                    completion?(false)
                }
                return
            }
            guard let data, let body = String(data: data, encoding: .utf8) else {
                DispatchQueue.main.async {
                    self.refreshingSub = false
                    self.lastError = "Empty or unreadable subscription response."
                    completion?(false)
                }
                return
            }
            let parsed = VpnSubscription.decode(body)
            guard !parsed.isEmpty else {
                DispatchQueue.main.async {
                    self.refreshingSub = false
                    self.lastError = "No valid vless:// nodes found in subscription."
                    completion?(false)
                }
                return
            }
            DispatchQueue.main.async {
                self.nodes = parsed
                if !parsed.contains(where: { $0.id == self.selectedNodeId }) {
                    self.selectedNodeId = parsed[0].id
                }
                self.saveState()
                self.refreshingSub = false
                self.lastError = nil
                completion?(true)
            }
        }.resume()
    }

    // MARK: - Selection & Mode Changes

    func selectNode(_ id: String) {
        guard selectedNodeId != id else { return }
        selectedNodeId = id
        if connected { restart() }
    }

    func setMode(_ newMode: VpnMode) {
        guard mode != newMode else { return }
        mode = newMode
        if connected { restart() }
    }

    func setTransport(_ newTransport: VpnTransportMode) {
        guard transport != newTransport else { return }
        transport = newTransport
        if connected { restart() }
    }

    func toggle() {
        if connected { stop() } else { start() }
    }

    func restart() {
        stop { [weak self] in
            self?.start()
        }
    }

    // MARK: - Start / Stop

    func start() {
        guard !busy, !connected else { return }
        guard binaryReady else {
            lastError = "Missing Xray binary at \(xrayURL.path)."
            return
        }
        guard let node = selectedNode else {
            lastError = "No node selected. Refresh subscription first."
            return
        }

        let curMode = mode
        let curTransport = transport
        let curApplyProxy = applySystemProxy
        let curSubHost = URL(string: subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host
        let curGeo = hasGeoAssets

        busy = true
        lastError = nil
        exitIP = "—"
        latencyMs = nil

        queue.async { [weak self] in
            guard let self else { return }
            self.stopping = false

            // Ensure no orphaned proxy daemon is holding our ports before starting
            self.cleanupStaleProxyProcessSync()

            if self.isPidAlive(from: self.tunPidURL) {
                self.finishStartError("A previous TUN process is still running. Press Disconnect first.")
                return
            }

            let netCtx = self.detectNetworkContextSync()
            let rules = VpnRules.load(from: self.rulesURL)
            DispatchQueue.main.async {
                self.rules = rules
                self.rulesDirty = false
            }

            do {
                let cfgData = try VpnConfigBuilder.buildJSONData(
                    node: node,
                    mode: curMode,
                    transport: curTransport,
                    rules: rules,
                    socksPort: self.socksPort,
                    httpPort: self.httpPort,
                    subscriptionHost: curSubHost,
                    outboundInterface: netCtx.interface,
                    hasGeoAssets: curGeo,
                    tunName: self.tunName
                )
                try self.writePrivate(cfgData, to: self.configURL)
            } catch {
                self.finishStartError("Failed to write Xray config: \(error.localizedDescription)")
                return
            }

            let test = self.runSync(self.xrayURL.path, ["run", "-test", "-c", self.configURL.path], env: self.baseEnv())
            if test.code != 0 {
                let tail = Self.lastNonEmptyLine(test.stderr.isEmpty ? test.stdout : test.stderr)
                self.finishStartError("Invalid Xray config: \(tail)")
                return
            }

            if self.stopping {
                self.finishStartError("Start cancelled.")
                return
            }

            if curTransport == .tun {
                self.startTun()
            } else {
                self.startProxy(rules: rules, applyProxy: curApplyProxy, service: netCtx.service)
            }
        }
    }

    private func startProxy(rules: VpnRules, applyProxy: Bool, service: String) {
        ensureDirectories()
        FileManager.default.createFile(atPath: proxyLogURL.path, contents: Data(), attributes: [.posixPermissions: 0o600])
        let handle = try? FileHandle(forWritingTo: proxyLogURL)
        self.logHandle = handle

        let p = Process()
        p.executableURL = xrayURL
        p.arguments = ["run", "-c", configURL.path]
        p.environment = baseEnv()
        p.standardOutput = handle
        p.standardError = handle
        p.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.queue.async {
                guard self.proc === proc else { return }
                let unexpected = !self.stopping
                self.proc = nil
                try? self.logHandle?.close()
                self.logHandle = nil
                try? FileManager.default.removeItem(at: self.proxyPidURL)
                let rollbackErr = self.restoreProxyIfNeededSync()
                let tail = unexpected ? self.readLogTail(self.proxyLogURL) : ""
                DispatchQueue.main.async {
                    self.connected = false
                    self.busy = false
                    self.latencyMs = nil
                    if let rollbackErr {
                        self.lastError = "Proxy rollback failed: \(rollbackErr)"
                    } else if unexpected {
                        self.lastError = tail.isEmpty ? "Xray exited unexpectedly (\(proc.terminationStatus))." : "Xray stopped: \(tail)"
                    }
                }
            }
        }

        do {
            try p.run()
            self.proc = p
            try? writePrivate(Data("\(p.processIdentifier)\n".utf8), to: proxyPidURL)
        } catch {
            try? handle?.close()
            self.logHandle = nil
            finishStartError("Failed to launch Xray: \(error.localizedDescription)")
            return
        }

        guard !stopping else {
            terminateProxyProcessSync()
            finishStartError("Start cancelled.")
            return
        }

        guard waitForLocalPort(httpPort, timeout: 4.0) else {
            let tail = readLogTail(proxyLogURL)
            terminateProxyProcessSync()
            finishStartError(tail.isEmpty ? "Xray did not open local port \(httpPort)." : "Xray failed: \(tail)")
            return
        }

        guard !stopping else {
            terminateProxyProcessSync()
            finishStartError("Start cancelled.")
            return
        }

        if applyProxy {
            if let err = backupAndApplyProxySync(service: service, bypass: rules.bypassDomains) {
                terminateProxyProcessSync()
                finishStartError("Proxy setup failed: \(err)")
                return
            }
        }

        DispatchQueue.main.async {
            self.connected = true
            self.busy = false
            self.lastError = nil
            self.probeConnection()
        }
    }

    private func startTun() {
        let binEsc = Self.shellQuote(xrayURL.path)
        let cfgEsc = Self.shellQuote(configURL.path)
        let logEsc = Self.shellQuote(tunLogURL.path)
        let pidEsc = Self.shellQuote(tunPidURL.path)
        let assetEsc = Self.shellQuote(binDir.path)

        let shellCmd = "umask 077; GODEBUG=multipathtcp=0 XRAY_LOCATION_ASSET=\(assetEsc) nohup \(binEsc) run -c \(cfgEsc) >\(logEsc) 2>&1 < /dev/null & echo $! > \(pidEsc)"
        let appleScript = "do shell script \(Self.appleScriptQuote(shellCmd)) with administrator privileges"

        let r = runSync("/usr/bin/osascript", ["-e", appleScript], env: nil)
        if r.code != 0 {
            let msg = Self.lastNonEmptyLine(r.stderr.isEmpty ? r.stdout : r.stderr)
            finishStartError(msg.lowercased().contains("cancel") ? "Admin prompt cancelled." : "TUN launch failed: \(msg)")
            return
        }

        if let rawPid = try? String(contentsOf: tunPidURL, encoding: .utf8),
           let parsed = Int32(rawPid.trimmingCharacters(in: .whitespacesAndNewlines)) {
            self.tunPID = parsed
        }

        guard waitForLocalPort(httpPort, timeout: 5.0) else {
            let tail = readLogTail(tunLogURL)
            _ = stopTunSync(interactive: false)
            finishStartError(tail.isEmpty ? "TUN mode failed to start." : "TUN failed: \(tail)")
            return
        }

        DispatchQueue.main.async {
            self.connected = true
            self.busy = false
            self.lastError = nil
            self.probeConnection()
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        guard !busy else {
            completion?()
            return
        }
        busy = true
        queue.async { [weak self] in
            guard let self else { return }
            self.stopping = true
            let rollbackErr = self.restoreProxyIfNeededSync()
            self.terminateProxyProcessSync()
            let tunStopped = self.stopTunSync(interactive: true)
            let tunStillRunning = !tunStopped
            DispatchQueue.main.async {
                self.busy = false
                if let rollbackErr {
                    self.lastError = "Proxy rollback failed: \(rollbackErr)"
                } else if tunStillRunning {
                    self.connected = true
                    self.lastError = "TUN process is still running; approve the admin prompt to disconnect."
                } else {
                    self.connected = false
                    self.exitIP = "—"
                    self.latencyMs = nil
                    if rollbackErr == nil { self.lastError = nil }
                }
                completion?()
            }
        }
    }

    /// Synchronous cleanup called from `NSApplication.willTerminateNotification`.
    func stopSync() {
        queue.sync {
            stopping = true
            _ = restoreProxyIfNeededSync()
            terminateProxyProcessSync()
            _ = stopTunSync(interactive: false)
        }
    }

    private func terminateProxyProcessSync() {
        if let p = proc {
            proc = nil
            if p.isRunning {
                p.terminate()
                let deadline = Date().addingTimeInterval(1.0)
                while p.isRunning && Date() < deadline {
                    usleep(50_000)
                }
                if p.isRunning {
                    kill(p.processIdentifier, SIGKILL)
                }
            }
            try? logHandle?.close()
            logHandle = nil
            try? FileManager.default.removeItem(at: proxyPidURL)
        }
        cleanupStaleProxyProcessSync()
    }

    /// Returns `true` when no TUN process remains running (or PID file is absent/stale).
    private func stopTunSync(interactive: Bool) -> Bool {
        var pid = tunPID
        if pid == nil, let raw = try? String(contentsOf: tunPidURL, encoding: .utf8) {
            pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let pid, pid > 1 else {
            tunPID = nil
            try? FileManager.default.removeItem(at: tunPidURL)
            return true
        }
        if !isProcessAlive(pid) || !isXrayProcess(pid) {
            tunPID = nil
            try? FileManager.default.removeItem(at: tunPidURL)
            return true
        }
        if kill(pid, SIGTERM) != 0 && errno == EPERM {
            guard interactive else {
                // Keep tunPidURL intact so next launch/disconnect knows root TUN is still alive.
                return false
            }
            let cmd = "kill -TERM \(pid) 2>/dev/null || true"
            let r = runSync("/usr/bin/osascript", ["-e", "do shell script \(Self.appleScriptQuote(cmd)) with administrator privileges"], env: nil)
            if r.code != 0 {
                return false
            }
        }
        let deadline = Date().addingTimeInterval(1.5)
        while isProcessAlive(pid) && Date() < deadline {
            usleep(100_000)
        }
        if isProcessAlive(pid) {
            return false
        }
        tunPID = nil
        try? FileManager.default.removeItem(at: tunPidURL)
        return true
    }

    private func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private func isPidAlive(from url: URL) -> Bool {
        guard let raw = try? String(contentsOf: url, encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return isProcessAlive(pid)
    }

    private func isXrayProcess(_ pid: pid_t) -> Bool {
        let check = runSync("/bin/ps", ["-p", "\(pid)", "-o", "comm="])
        let comm = check.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return comm.hasSuffix("/xray") || comm == "xray"
    }

    private func cleanupStaleProxyProcessSync() {
        guard let raw = try? String(contentsOf: proxyPidURL, encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1 else {
            try? FileManager.default.removeItem(at: proxyPidURL)
            return
        }
        if isProcessAlive(pid) && isXrayProcess(pid) {
            kill(pid, SIGTERM)
            let deadline = Date().addingTimeInterval(1.0)
            while isProcessAlive(pid) && Date() < deadline {
                usleep(50_000)
            }
            if isProcessAlive(pid) {
                kill(pid, SIGKILL)
            }
        }
        try? FileManager.default.removeItem(at: proxyPidURL)
    }

    private func finishStartError(_ message: String) {
        DispatchQueue.main.async {
            self.connected = false
            self.busy = false
            self.lastError = message
        }
    }

    // MARK: - Probe

    private func startProbeTimer() {
        stopProbeTimer()
        let t = Timer(timeInterval: 10.0, repeats: true) { [weak self] _ in
            self?.probeConnection(reportErrors: false)
        }
        RunLoop.main.add(t, forMode: .common)
        probeTimer = t
    }

    private func stopProbeTimer() {
        probeTimer?.invalidate()
        probeTimer = nil
        probeInFlight = false
    }

    func probeConnection(reportErrors: Bool = true) {
        guard !probeInFlight else { return }
        guard let url = URL(string: "https://api.ipify.org") else { return }
        probeInFlight = true
        let port = httpPort
        let start = Date()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: port,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: port
        ]
        let session = URLSession(configuration: cfg)
        session.dataTask(with: url) { [weak self] data, _, err in
            defer { session.invalidateAndCancel() }
            guard let self else { return }
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            let ip = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                self.probeInFlight = false
                guard self.connected else { return }
                if err == nil, VpnConfigBuilder.isIPAddress(ip) {
                    self.exitIP = ip
                    self.latencyMs = ms
                    if self.lastError?.hasPrefix("Probe failed:") == true {
                        self.lastError = nil
                    }
                } else {
                    self.latencyMs = nil
                    if reportErrors {
                        self.exitIP = "—"
                        if let err {
                            self.lastError = "Probe failed: \(err.localizedDescription)"
                        }
                    }
                }
            }
        }.resume()
    }

    // MARK: - Crash Recovery & System Proxy Backup / Apply / Rollback

    private func recoverStaleState() {
        queue.async { [weak self] in
            guard let self else { return }
            self.cleanupStaleProxyProcessSync()
            if let err = self.restoreProxyIfNeededSync() {
                DispatchQueue.main.async {
                    self.lastError = "Recovered stale proxy failed: \(err)"
                }
            }
            if self.isPidAlive(from: self.tunPidURL),
               let raw = try? String(contentsOf: self.tunPidURL, encoding: .utf8),
               let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                self.tunPID = pid
                DispatchQueue.main.async {
                    self.transport = .tun
                    self.connected = true
                    self.lastError = "Detected running TUN session from previous launch."
                }
            } else {
                try? FileManager.default.removeItem(at: self.tunPidURL)
            }
        }
    }

    private func backupAndApplyProxySync(service: String, bypass: [String]) -> String? {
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
    private func restoreProxyIfNeededSync() -> String? {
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

    private func detectNetworkContext() {
        queue.async { [weak self] in
            _ = self?.detectNetworkContextSync()
        }
    }

    @discardableResult
    private func detectNetworkContextSync() -> (interface: String?, service: String) {
        let iface = Self.detectPhysicalInterface(netstatOutput: runSync("/usr/sbin/netstat", ["-rn", "-f", "inet"]).stdout)
        let svc = Self.serviceName(forDevice: iface, hardwarePortsOutput: runSync("/usr/sbin/networksetup", ["-listallhardwareports"]).stdout) ?? "Wi-Fi"
        DispatchQueue.main.async {
            self.activeInterface = iface
            self.activeService = svc
        }
        return (iface, svc)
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

    private func waitForLocalPort(_ port: Int, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if stopping { return false }
            if isPortOpen(port) { return true }
            if let p = proc, !p.isRunning { return false }
            usleep(100_000)
        }
        return false
    }

    private func isPortOpen(_ port: Int) -> Bool {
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

    private func readLogTail(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return Self.lastNonEmptyLine(text)
    }

    private static func lastNonEmptyLine(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty } ?? ""
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptQuote(_ s: String) -> String {
        let esc = s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + esc + "\""
    }

    private func runSync(_ path: String, _ args: [String], env: [String: String]? = nil) -> (code: Int32, stdout: String, stderr: String) {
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
