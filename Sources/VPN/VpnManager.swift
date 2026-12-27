import AppKit
import Combine
import Darwin
import Foundation

final class VpnManager: ObservableObject {
    static let shared = VpnManager()

    let socksPort = 20808
    let httpPort = 20809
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
    @Published var conflictingTun: String? = nil
    @Published var tunHelperInstalled = false
    @Published var tunHelperVersion = 0
    @Published var tunHelperBusy = false
    @Published var lastError: String? = nil
    @Published var rules: VpnRules = .defaultRules
    @Published var rulesDirty = false
    @Published var ruleInput = ""
    @Published var ruleFilter = ""
    @Published var ruleTab: VpnRuleBucket = .proxy
    @Published var ruleError: String? = nil

    var tunHelperReady: Bool {
        tunHelperInstalled && tunHelperVersion >= VpnDaemonClient.expectedHelperVersion
    }

    var tunHelperNeedsUpdate: Bool {
        tunHelperInstalled && tunHelperVersion < VpnDaemonClient.expectedHelperVersion
    }

    // All mutable runtime process state below is accessed strictly on `queue`.
    let queue = DispatchQueue(label: "com.lov3u.sino.vpn", qos: .userInitiated)
    var proc: Process?
    var logHandle: FileHandle?
    var tunActive = false
    private let stopLock = NSLock()
    private var _stopping = false
    var stopping: Bool {
        get { stopLock.lock(); defer { stopLock.unlock() }; return _stopping }
        set { stopLock.lock(); _stopping = newValue; stopLock.unlock() }
    }
    // Main-thread probe scheduling state.
    var probeTimer: Timer?
    var probeInFlight = false

    struct PersistedState: Codable {
        var subscriptionURL: String
        var nodes: [VpnNode]
    }

    let appSupportDir: URL
    var binDir: URL { appSupportDir.appendingPathComponent("bin", isDirectory: true) }
    var xrayURL: URL { binDir.appendingPathComponent("xray") }
    var geoIPURL: URL { binDir.appendingPathComponent("geoip.dat") }
    var geoSiteURL: URL { binDir.appendingPathComponent("geosite.dat") }
    var rulesURL: URL { appSupportDir.appendingPathComponent("vpn-rules.json") }
    var stateURL: URL { appSupportDir.appendingPathComponent("vpn-state.json") }
    var configURL: URL { appSupportDir.appendingPathComponent("vpn-config.json") }
    var backupURL: URL { appSupportDir.appendingPathComponent("vpn-proxy-backup.json") }
    var proxyLogURL: URL { appSupportDir.appendingPathComponent("vpn-xray-proxy.log") }
    var proxyPidURL: URL { appSupportDir.appendingPathComponent("vpn-proxy.pid") }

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

    init() {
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

    func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: appSupportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: binDir, withIntermediateDirectories: true)
    }

    func writePrivate(_ data: Data, to url: URL) throws {
        ensureDirectories()
        try data.write(to: url, options: .atomic)
        chmod(url.path, 0o600)
    }

    func loadState() {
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

    func persistRules() {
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

    func saveState() {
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

    func refreshTunHelperStatus() {
        queue.async { [weak self] in
            self?.syncTunDaemonState(onRecovery: false)
        }
    }

    func installTunHelper() {
        guard !tunHelperBusy, !busy else { return }
        guard binaryReady else {
            lastError = "Missing Xray binary at \(xrayURL.path)."
            return
        }
        tunHelperBusy = true
        lastError = nil
        let srcDir = binDir.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = VpnDaemonClient.installHelper(srcBinDir: srcDir)
            let ver = res.ok ? (VpnDaemonClient.version() ?? 0) : 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.tunHelperBusy = false
                if res.ok {
                    self.tunHelperInstalled = ver > 0
                    self.tunHelperVersion = ver
                    self.lastError = nil
                    self.refreshTunHelperStatus()
                } else {
                    self.lastError = res.error ?? "TUN helper install failed."
                    self.refreshTunHelperStatus()
                }
            }
        }
    }

    func syncTunCore() {
        guard !tunHelperBusy, !busy else { return }
        guard binaryReady else {
            lastError = "Missing Xray binary at \(xrayURL.path)."
            return
        }
        tunHelperBusy = true
        lastError = nil
        let srcDir = binDir.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = VpnDaemonClient.syncCore(srcBinDir: srcDir)
            DispatchQueue.main.async {
                guard let self else { return }
                self.tunHelperBusy = false
                if res.ok {
                    self.lastError = nil
                    self.refreshTunHelperStatus()
                } else {
                    self.lastError = res.error ?? "TUN Xray sync failed."
                }
            }
        }
    }

    func uninstallTunHelper() {
        guard !tunHelperBusy, !busy else { return }
        tunHelperBusy = true
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = VpnDaemonClient.uninstallHelper()
            DispatchQueue.main.async {
                guard let self else { return }
                self.tunHelperBusy = false
                if res.ok {
                    self.queue.async { self.tunActive = false }
                    self.tunHelperInstalled = false
                    self.tunHelperVersion = 0
                    if self.transport == .tun && self.connected {
                        self.connected = false
                        self.exitIP = "—"
                        self.latencyMs = nil
                    }
                    self.lastError = nil
                } else {
                    self.lastError = res.error ?? "TUN helper uninstall failed."
                    self.refreshTunHelperStatus()
                }
            }
        }
    }

    func baseEnv() -> [String: String] {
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
        if transport == .proxy && !binaryReady {
            lastError = "Missing Xray binary at \(xrayURL.path)."
            return
        }
        guard let node = selectedNode else {
            lastError = "No node selected. Refresh subscription first."
            return
        }
        if transport == .tun && !tunHelperInstalled && !VpnDaemonClient.socketExists {
            lastError = "TUN helper is not installed. Open Settings → VPN → Runtime to install it."
            return
        }
        if transport == .tun && tunHelperNeedsUpdate {
            lastError = "TUN helper needs an update. Open Settings → VPN → Runtime and click Update."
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

            if VpnDaemonClient.socketExists, let st = try? VpnDaemonClient.status(), st.running {
                self.tunActive = true
                DispatchQueue.main.async {
                    self.transport = .tun
                    self.connected = true
                    self.busy = false
                    self.lastError = "A previous TUN session is still running. Press Disconnect first."
                }
                return
            }

            if self.isPortOpen(self.socksPort) || self.isPortOpen(self.httpPort) {
                let busyPort = self.isPortOpen(self.httpPort) ? self.httpPort : self.socksPort
                self.finishStartError("Local port \(busyPort) is already in use by another app.")
                return
            }

            let netCtx = self.detectNetworkContextSync()
            let rules = VpnRules.load(from: self.rulesURL)
            DispatchQueue.main.async {
                self.rules = rules
                self.rulesDirty = false
            }

            if curTransport == .tun {
                guard let ver = VpnDaemonClient.version(), ver > 0 else {
                    DispatchQueue.main.async {
                        self.tunHelperInstalled = false
                        self.tunHelperVersion = 0
                    }
                    self.finishStartError("TUN helper is not installed. Open Settings → VPN → Runtime to install it.")
                    return
                }
                DispatchQueue.main.async {
                    self.tunHelperInstalled = true
                    self.tunHelperVersion = ver
                }
                guard ver >= VpnDaemonClient.expectedHelperVersion else {
                    self.finishStartError("TUN helper needs an update. Open Settings → VPN → Runtime and click Update.")
                    return
                }
                guard let iface = netCtx.interface, VpnDaemonClient.isValidInterface(iface) else {
                    self.finishStartError("Could not detect active physical network interface.")
                    return
                }
                let upstreamDNS = self.resolveUpstreamDNSSync(interface: iface, service: netCtx.service)
                let cfgData: Data
                do {
                    cfgData = try VpnConfigBuilder.buildJSONData(
                        node: node,
                        mode: curMode,
                        transport: .tun,
                        rules: rules,
                        socksPort: self.socksPort,
                        httpPort: self.httpPort,
                        subscriptionHost: curSubHost,
                        outboundInterface: iface,
                        hasGeoAssets: curGeo,
                        tunName: self.tunName,
                        hijackDNS: true,
                        dnsListenPort: 53,
                        directDnsOverride: upstreamDNS
                    )
                } catch {
                    self.finishStartError("Failed to build Xray config: \(error.localizedDescription)")
                    return
                }
                if self.stopping {
                    self.finishStartError("Start cancelled.")
                    return
                }
                self.startTun(configData: cfgData, interface: iface, service: netCtx.service)
                return
            }

            do {
                let cfgData = try VpnConfigBuilder.buildJSONData(
                    node: node,
                    mode: curMode,
                    transport: .proxy,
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

            self.startProxy(rules: rules, applyProxy: curApplyProxy, service: netCtx.service)
        }
    }

    func startProxy(rules: VpnRules, applyProxy: Bool, service: String) {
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

    func startTun(configData: Data, interface: String, service: String) {
        do {
            _ = try VpnDaemonClient.start(
                iface: interface,
                httpPort: httpPort,
                service: service,
                configData: configData,
                timeoutSec: 12
            )
            if stopping {
                try? VpnDaemonClient.stop(timeoutSec: 3)
                tunActive = false
                finishStartError("Start cancelled.")
                return
            }
            tunActive = true
            DispatchQueue.main.async {
                self.connected = true
                self.busy = false
                self.lastError = nil
                self.probeConnection()
            }
        } catch let err as VpnDaemonError {
            if case .socketUnavailable = err {
                DispatchQueue.main.async {
                    self.tunHelperInstalled = false
                    self.tunHelperVersion = 0
                }
                finishStartError("TUN helper is not running. Open Settings → VPN → Runtime to install it.")
                return
            }
            let logTail = Self.lastNonEmptyLine(VpnDaemonClient.logTail(timeoutSec: 2))
            let msg = err.localizedDescription
            let full: String
            if !logTail.isEmpty && !msg.contains(logTail) {
                full = msg.isEmpty ? "TUN failed: \(logTail)" : "TUN failed: \(msg) — \(logTail)"
            } else {
                full = msg.isEmpty ? "TUN mode failed to start." : "TUN failed: \(msg)"
            }
            finishStartError(full)
        } catch {
            finishStartError("TUN failed: \(error.localizedDescription)")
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
            let tunErr = self.stopTunViaDaemonSync(timeoutSec: 3)
            let tunStillRunning = self.tunActive
            DispatchQueue.main.async {
                self.busy = false
                if let rollbackErr {
                    self.lastError = "Proxy rollback failed: \(rollbackErr)"
                } else if let tunErr {
                    self.connected = tunStillRunning
                    self.lastError = "TUN stop failed: \(tunErr)"
                } else {
                    self.connected = false
                    self.exitIP = "—"
                    self.latencyMs = nil
                    self.lastError = nil
                }
                completion?()
            }
        }
    }

    /// Synchronous bounded cleanup (<= 3s) called from `NSApplication.willTerminateNotification`.
    func stopSync() {
        stopping = true
        let group = DispatchGroup()
        group.enter()
        queue.async { [weak self] in
            defer { group.leave() }
            guard let self else { return }
            _ = self.restoreProxyIfNeededSync()
            self.terminateProxyProcessSync()
        }
        if VpnDaemonClient.socketExists {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                try? VpnDaemonClient.stop(timeoutSec: 2)
            }
        }
        _ = group.wait(timeout: .now() + 2.8)
    }

    func terminateProxyProcessSync() {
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

    /// Returns `nil` when stopped cleanly (or daemon is absent); error string if STOP/DNS restore failed.
    func stopTunViaDaemonSync(timeoutSec: Int) -> String? {
        guard tunActive || VpnDaemonClient.socketExists else {
            tunActive = false
            return nil
        }
        do {
            try VpnDaemonClient.stop(timeoutSec: timeoutSec)
            tunActive = false
            return nil
        } catch let err as VpnDaemonError {
            if case .socketUnavailable = err {
                tunActive = false
                return nil
            }
            if let st = try? VpnDaemonClient.status(timeoutSec: 1) {
                tunActive = st.running
            }
            return err.localizedDescription
        } catch {
            return error.localizedDescription
        }
    }

    func isProcessAlive(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    func isXrayProcess(_ pid: pid_t) -> Bool {
        let check = runSync("/bin/ps", ["-p", "\(pid)", "-o", "comm="])
        let comm = check.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return comm.hasSuffix("/xray") || comm == "xray"
    }

    func cleanupStaleProxyProcessSync() {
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

    func finishStartError(_ message: String) {
        DispatchQueue.main.async {
            self.connected = false
            self.busy = false
            self.lastError = message
        }
    }

    // MARK: - Probe

    func startProbeTimer() {
        stopProbeTimer()
        let t = Timer(timeInterval: 10.0, repeats: true) { [weak self] _ in
            self?.probeConnection(reportErrors: false)
        }
        RunLoop.main.add(t, forMode: .common)
        probeTimer = t
    }

    func stopProbeTimer() {
        probeTimer?.invalidate()
        probeTimer = nil
        probeInFlight = false
    }

    func probeConnection(reportErrors: Bool = true) {
        guard !probeInFlight else { return }
        guard let url = URL(string: "https://api.ipify.org") else { return }
        probeInFlight = true
        let isTun = transport == .tun
        let port = httpPort
        let start = Date()
        if isTun {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                let st = try? VpnDaemonClient.status(timeoutSec: 2)
                if let st, !st.running {
                    let tail = Self.lastNonEmptyLine(VpnDaemonClient.logTail(timeoutSec: 2))
                    self.queue.async { self.tunActive = false }
                    DispatchQueue.main.async {
                        self.probeInFlight = false
                        guard self.connected, self.transport == .tun else { return }
                        self.connected = false
                        self.exitIP = "—"
                        self.latencyMs = nil
                        self.lastError = tail.isEmpty ? "TUN daemon stopped unexpectedly." : "TUN stopped: \(tail)"
                    }
                    return
                }
                self.runIpProbe(url: url, port: port, start: start, reportErrors: reportErrors)
            }
            return
        }
        runIpProbe(url: url, port: port, start: start, reportErrors: reportErrors)
    }

    private func runIpProbe(url: URL, port: Int, start: Date, reportErrors: Bool) {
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
}
