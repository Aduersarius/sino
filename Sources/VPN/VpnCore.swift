import Foundation

enum VpnMode: String, Codable, CaseIterable {
    case smart
    case global
    case direct

    var title: String {
        switch self {
        case .smart: return "Smart"
        case .global: return "Global"
        case .direct: return "Direct"
        }
    }
}

enum VpnTransportMode: String, Codable, CaseIterable {
    case proxy
    case tun

    var title: String {
        switch self {
        case .proxy: return "System Proxy"
        case .tun: return "TUN (Admin)"
        }
    }
}

struct VpnNode: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let address: String
    let port: Int
    let uuid: String
    let network: String
    let security: String
    let sni: String
    let fingerprint: String
    let publicKey: String
    let shortId: String
    let spiderX: String
    let flow: String
    let serviceName: String
    let grpcMultiMode: Bool
    let path: String
    let host: String
    let xhttpMode: String
    let alpn: [String]
    let allowInsecure: Bool

    var shortProtocolLabel: String {
        let sec = security == "reality" ? "Reality" : (security == "tls" ? "TLS" : "Plain")
        let transport: String
        switch network {
        case "tcp": transport = flow.contains("vision") ? "Vision" : "TCP"
        case "grpc": transport = "gRPC"
        case "xhttp", "splithttp": transport = "XHTTP"
        case "ws": transport = "WS"
        case "httpupgrade": transport = "HTTPUpgrade"
        default: transport = network.uppercased()
        }
        return "\(sec) · \(transport)"
    }

    static func parse(_ rawLine: String) -> VpnNode? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        guard trimmed.lowercased().hasPrefix("vless://"),
              let comps = URLComponents(string: trimmed),
              let rawHost = comps.host, !rawHost.isEmpty,
              let uuid = comps.user, !uuid.isEmpty else {
            return nil
        }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty else { return nil }
        let port = comps.port ?? 443
        guard (1...65535).contains(port) else { return nil }

        var q: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            q[item.name.lowercased()] = item.value ?? ""
        }

        let rawNet = (q["type"] ?? "tcp").lowercased()
        let network: String
        switch rawNet {
        case "", "raw", "tcp": network = "tcp"
        case "splithttp": network = "xhttp"
        default: network = rawNet
        }

        let security = (q["security"] ?? "none").lowercased()
        let sni = q["sni"] ?? q["servername"] ?? ""
        let rawFP = q["fp"] ?? ""
        let fingerprint = !rawFP.isEmpty ? rawFP : (security == "reality" ? "chrome" : "")
        let publicKey = q["pbk"] ?? ""
        let shortId = q["sid"] ?? ""
        let spiderX = (q["spx"]?.isEmpty == false) ? q["spx"]! : "/"
        let flow = q["flow"] ?? ""
        let serviceName = q["servicename"] ?? ""
        let mode = q["mode"] ?? ""
        let grpcMultiMode = network == "grpc" && mode.lowercased() == "multi"
        let xhttpMode = (network == "xhttp" && !mode.isEmpty) ? mode : "auto"
        let path = q["path"] ?? ""
        let wsHost = q["host"] ?? ""
        let alpn = (q["alpn"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let insecureRaw = (q["allowinsecure"] ?? "").lowercased()
        let allowInsecure = insecureRaw == "1" || insecureRaw == "true"

        let fragment = comps.fragment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = fragment.isEmpty ? "\(host):\(port)" : fragment
        let id = "\(host):\(port)|\(network)|\(sni)|\(shortId)|\(name)"

        return VpnNode(
            id: id,
            name: name,
            address: host,
            port: port,
            uuid: uuid,
            network: network,
            security: security,
            sni: sni,
            fingerprint: fingerprint,
            publicKey: publicKey,
            shortId: shortId,
            spiderX: spiderX,
            flow: flow,
            serviceName: serviceName,
            grpcMultiMode: grpcMultiMode,
            path: path,
            host: wsHost,
            xhttpMode: xhttpMode,
            alpn: alpn,
            allowInsecure: allowInsecure
        )
    }
}

enum VpnSubscription {
    static func decode(_ raw: String) -> [VpnNode] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let text: String
        if trimmed.lowercased().contains("vless://") {
            text = trimmed
        } else if let decoded = decodeBase64Flexible(trimmed) {
            text = decoded
        } else {
            return []
        }

        var seen = Set<String>()
        var result: [VpnNode] = []
        for line in text.components(separatedBy: .newlines) {
            guard let node = VpnNode.parse(line) else { continue }
            if seen.insert(node.id).inserted {
                result.append(node)
            }
        }
        return result
    }

    private static func decodeBase64Flexible(_ raw: String) -> String? {
        var compact = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = compact.count % 4
        if rem != 0 {
            compact.append(String(repeating: "=", count: 4 - rem))
        }
        guard let data = Data(base64Encoded: compact) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct VpnRules: Codable, Equatable {
    var priorityDirectDomains: [String]
    var priorityDirectIPs: [String]
    var proxyDomains: [String]
    var proxyIPs: [String]
    var directDomains: [String]
    var directIPs: [String]
    var bypassDomains: [String]
    var blockSMTP: Bool
    var blockBitTorrent: Bool
    var dnsServers: [String]
    var directDnsServers: [String]
    var queryStrategy: String

    static let defaultRules = VpnRules(
        priorityDirectDomains: [],
        priorityDirectIPs: [],
        proxyDomains: [],
        proxyIPs: [],
        directDomains: [
            "domain:local",
            "domain:lan",
            "domain:home.arpa",
            "full:captive.apple.com"
        ],
        directIPs: [
            "10.0.0.0/8",
            "100.64.0.0/10",
            "172.16.0.0/12",
            "192.168.0.0/16",
            "127.0.0.0/8",
            "169.254.0.0/16",
            "fc00::/7",
            "fe80::/10",
            "::1/128",
            "geoip:private"
        ],
        bypassDomains: [
            "127.0.0.1",
            "localhost",
            "*.local",
            "10.0.0.0/8",
            "172.16.0.0/12",
            "192.168.0.0/16",
            "100.64.0.0/10",
            "198.18.0.0/15",
            "captive.apple.com"
        ],
        blockSMTP: true,
        blockBitTorrent: true,
        dnsServers: [
            "https://9.9.9.9/dns-query",
            "https://dns.google/dns-query"
        ],
        directDnsServers: ["localhost"],
        queryStrategy: "UseIPv4"
    )

    init(
        priorityDirectDomains: [String],
        priorityDirectIPs: [String],
        proxyDomains: [String],
        proxyIPs: [String],
        directDomains: [String],
        directIPs: [String],
        bypassDomains: [String],
        blockSMTP: Bool,
        blockBitTorrent: Bool,
        dnsServers: [String],
        directDnsServers: [String],
        queryStrategy: String
    ) {
        self.priorityDirectDomains = priorityDirectDomains
        self.priorityDirectIPs = priorityDirectIPs
        self.proxyDomains = proxyDomains
        self.proxyIPs = proxyIPs
        self.directDomains = directDomains
        self.directIPs = directIPs
        self.bypassDomains = bypassDomains
        self.blockSMTP = blockSMTP
        self.blockBitTorrent = blockBitTorrent
        self.dnsServers = dnsServers
        self.directDnsServers = directDnsServers
        self.queryStrategy = queryStrategy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VpnRules.defaultRules
        priorityDirectDomains = try c.decodeIfPresent([String].self, forKey: .priorityDirectDomains) ?? d.priorityDirectDomains
        priorityDirectIPs = try c.decodeIfPresent([String].self, forKey: .priorityDirectIPs) ?? d.priorityDirectIPs
        proxyDomains = try c.decodeIfPresent([String].self, forKey: .proxyDomains) ?? d.proxyDomains
        proxyIPs = try c.decodeIfPresent([String].self, forKey: .proxyIPs) ?? d.proxyIPs
        directDomains = try c.decodeIfPresent([String].self, forKey: .directDomains) ?? d.directDomains
        directIPs = try c.decodeIfPresent([String].self, forKey: .directIPs) ?? d.directIPs
        bypassDomains = try c.decodeIfPresent([String].self, forKey: .bypassDomains) ?? d.bypassDomains
        blockSMTP = try c.decodeIfPresent(Bool.self, forKey: .blockSMTP) ?? d.blockSMTP
        blockBitTorrent = try c.decodeIfPresent(Bool.self, forKey: .blockBitTorrent) ?? d.blockBitTorrent
        dnsServers = try c.decodeIfPresent([String].self, forKey: .dnsServers) ?? d.dnsServers
        directDnsServers = try c.decodeIfPresent([String].self, forKey: .directDnsServers) ?? d.directDnsServers
        queryStrategy = try c.decodeIfPresent(String.self, forKey: .queryStrategy) ?? d.queryStrategy
    }

    static func load(from url: URL) -> VpnRules {
        guard let data = try? Data(contentsOf: url),
              let parsed = try? JSONDecoder().decode(VpnRules.self, from: data) else {
            return .defaultRules
        }
        return parsed
    }
}

enum VpnRuleBucket: String, CaseIterable, Identifiable {
    case proxy
    case direct
    case priorityDirect

    var id: String { rawValue }

    var title: String {
        switch self {
        case .proxy: return "VPN"
        case .direct: return "Direct"
        case .priorityDirect: return "Priority Direct"
        }
    }
}

struct VpnRuleEntry: Identifiable, Equatable {
    let bucket: VpnRuleBucket
    let value: String
    let isIP: Bool
    var id: String { "\(bucket.rawValue)|\(isIP ? "ip" : "dom")|\(value)" }

    var displayValue: String {
        if value.hasPrefix("domain:") { return String(value.dropFirst(7)) }
        return value
    }
}

enum VpnRulesEditor {
    static func normalize(_ raw: String) -> (value: String, isIP: Bool)? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()

        // Explicit Xray prefixes
        if lower.hasPrefix("geosite:") {
            let name = String(lower.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }) else { return nil }
            return ("geosite:\(name)", false)
        }
        if lower.hasPrefix("geoip:") {
            let name = String(lower.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }) else { return nil }
            return ("geoip:\(name)", true)
        }
        if lower.hasPrefix("full:") {
            let host = String(lower.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard isValidDomain(host) else { return nil }
            return ("full:\(host)", false)
        }
        if lower.hasPrefix("domain:") {
            let host = String(lower.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            guard isValidDomain(host) else { return nil }
            return ("domain:\(host)", false)
        }

        // Strip scheme/path/query/fragment if user pasted a URL
        if lower.contains("://") {
            guard let host = URLComponents(string: s)?.host?.lowercased(), !host.isEmpty else { return nil }
            s = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        } else if let slash = s.firstIndex(of: "/"), !isCIDR(s) {
            s = String(s[..<slash])
        }

        if s.hasPrefix("*.") { s = String(s.dropFirst(2)) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let candidate = s.lowercased()
        guard !candidate.isEmpty else { return nil }

        // IP / CIDR
        if isCIDR(candidate) {
            return (candidate, true)
        }
        if VpnConfigBuilder.isIPAddress(candidate) {
            return (VpnConfigBuilder.singleHostCIDR(candidate), true)
        }

        // Domain
        guard isValidDomain(candidate) else { return nil }
        return ("domain:\(candidate)", false)
    }

    static func isValidDomain(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253, !host.contains(".."),
              !host.hasPrefix("."), !host.hasSuffix("."),
              !host.hasPrefix("-"), !host.hasSuffix("-") else { return false }
        return host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil
    }

    static func isCIDR(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        let ip = String(parts[0])
        if VpnConfigBuilder.isIPv4(ip) { return (0...32).contains(prefix) }
        if VpnConfigBuilder.isIPv6(ip) { return (0...128).contains(prefix) }
        return false
    }

    static func bypassPattern(for normalizedValue: String, isIP: Bool) -> String? {
        let lower = normalizedValue.lowercased()
        if lower.hasPrefix("geosite:") || lower.hasPrefix("geoip:") { return nil }
        if isIP { return normalizedValue }
        if lower.hasPrefix("domain:") { return "*.\(normalizedValue.dropFirst(7))" }
        if lower.hasPrefix("full:") { return String(normalizedValue.dropFirst(5)) }
        return nil
    }

    static func entries(in rules: VpnRules, bucket: VpnRuleBucket, query: String = "") -> [VpnRuleEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let doms: [String]
        let ips: [String]
        switch bucket {
        case .proxy:
            doms = rules.proxyDomains
            ips = rules.proxyIPs
        case .direct:
            doms = rules.directDomains
            ips = rules.directIPs
        case .priorityDirect:
            doms = rules.priorityDirectDomains
            ips = rules.priorityDirectIPs
        }
        let all = doms.map { VpnRuleEntry(bucket: bucket, value: $0, isIP: false) }
            + ips.map { VpnRuleEntry(bucket: bucket, value: $0, isIP: true) }
        guard !q.isEmpty else { return all }
        return all.filter { $0.value.lowercased().contains(q) || $0.displayValue.lowercased().contains(q) }
    }

    static func count(in rules: VpnRules, bucket: VpnRuleBucket) -> Int {
        switch bucket {
        case .proxy: return rules.proxyDomains.count + rules.proxyIPs.count
        case .direct: return rules.directDomains.count + rules.directIPs.count
        case .priorityDirect: return rules.priorityDirectDomains.count + rules.priorityDirectIPs.count
        }
    }

    @discardableResult
    static func add(_ raw: String, to bucket: VpnRuleBucket, in rules: inout VpnRules) -> Bool {
        guard let norm = normalize(raw) else { return false }
        var added = false
        switch (bucket, norm.isIP) {
        case (.proxy, false):
            if !rules.proxyDomains.contains(norm.value) { rules.proxyDomains.append(norm.value); added = true }
        case (.proxy, true):
            if !rules.proxyIPs.contains(norm.value) { rules.proxyIPs.append(norm.value); added = true }
        case (.direct, false):
            if !rules.directDomains.contains(norm.value) { rules.directDomains.append(norm.value); added = true }
        case (.direct, true):
            if !rules.directIPs.contains(norm.value) { rules.directIPs.append(norm.value); added = true }
        case (.priorityDirect, false):
            if !rules.priorityDirectDomains.contains(norm.value) { rules.priorityDirectDomains.append(norm.value); added = true }
        case (.priorityDirect, true):
            if !rules.priorityDirectIPs.contains(norm.value) { rules.priorityDirectIPs.append(norm.value); added = true }
        }
        if added, bucket != .proxy, let bp = bypassPattern(for: norm.value, isIP: norm.isIP), !rules.bypassDomains.contains(bp) {
            rules.bypassDomains.append(bp)
        }
        return added
    }

    static func remove(_ entry: VpnRuleEntry, from rules: inout VpnRules) {
        switch (entry.bucket, entry.isIP) {
        case (.proxy, false):
            rules.proxyDomains.removeAll { $0 == entry.value }
        case (.proxy, true):
            rules.proxyIPs.removeAll { $0 == entry.value }
        case (.direct, false):
            rules.directDomains.removeAll { $0 == entry.value }
        case (.direct, true):
            rules.directIPs.removeAll { $0 == entry.value }
        case (.priorityDirect, false):
            rules.priorityDirectDomains.removeAll { $0 == entry.value }
        case (.priorityDirect, true):
            rules.priorityDirectIPs.removeAll { $0 == entry.value }
        }
        if entry.bucket != .proxy, let bp = bypassPattern(for: entry.value, isIP: entry.isIP) {
            let stillReferenced = rules.directDomains.contains(entry.value)
                || rules.directIPs.contains(entry.value)
                || rules.priorityDirectDomains.contains(entry.value)
                || rules.priorityDirectIPs.contains(entry.value)
            if !stillReferenced {
                rules.bypassDomains.removeAll { $0 == bp }
            }
        }
    }
}

struct VpnProxyEndpoint: Codable, Equatable {
    var enabled: Bool
    var server: String
    var port: Int
}

struct VpnProxySnapshot: Codable, Equatable {
    var service: String
    var web: VpnProxyEndpoint
    var secureWeb: VpnProxyEndpoint
    var socks: VpnProxyEndpoint
    var bypassDomains: [String]
}

enum VpnProxyParser {
    static func parseEndpoint(_ output: String) -> VpnProxyEndpoint {
        var enabled = false
        var server = ""
        var port = 0
        for line in output.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "enabled":
                enabled = parts[1].lowercased() == "yes"
            case "server":
                server = parts[1]
            case "port":
                port = Int(parts[1]) ?? 0
            default:
                break
            }
        }
        return VpnProxyEndpoint(enabled: enabled, server: server, port: port)
    }

    static func parseBypassDomains(_ output: String) -> [String] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.lowercased().hasPrefix("there aren't any bypass domains") {
            return []
        }
        return trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

struct VpnDnsSnapshot: Codable, Equatable {
    var service: String
    var servers: [String]
}

enum VpnDnsParser {
    static let defaultFallbackIP = "9.9.9.9"

    static func parseServers(_ output: String) -> [String] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.lowercased().hasPrefix("there aren't any dns servers set") {
            return []
        }
        return trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { VpnConfigBuilder.isIPAddress($0) }
    }

    static func isLoopbackOrReservedDNS(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return true }
        if s == "localhost" || s == "localhost." || s.hasSuffix(".localhost") {
            return true
        }
        if VpnConfigBuilder.isIPv4(s) {
            let octets = s.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4 else { return true }
            if octets[0] == 127 || octets[0] == 0 { return true }
            if octets[0] == 198 && (octets[1] == 18 || octets[1] == 19) { return true }
            return false
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, s, &addr6) == 1 {
            return withUnsafeBytes(of: &addr6) { bytes in
                let allZero = bytes.allSatisfy { $0 == 0 }
                if allZero { return true }
                let isLoopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
                return isLoopback
            }
        }
        return false
    }

    static func selectUpstreamServer(from candidates: [String], fallback: String = defaultFallbackIP) -> String {
        for raw in candidates {
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if VpnConfigBuilder.isIPAddress(s) && !isLoopbackOrReservedDNS(s) {
                return s
            }
        }
        return fallback
    }
}

enum VpnConfigBuilder {
    static func isIPv4(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            guard let n = Int(p), n >= 0, n <= 255 else { return false }
            return String(n) == p
        }
    }

    static func isIPv6(_ s: String) -> Bool {
        s.contains(":") && s.range(of: #"^[0-9a-fA-F:]+$"#, options: .regularExpression) != nil
    }

    static func isIPAddress(_ s: String) -> Bool {
        isIPv4(s) || isIPv6(s)
    }

    static func singleHostCIDR(_ ip: String) -> String {
        if ip.contains("/") { return ip }
        return isIPv6(ip) ? "\(ip)/128" : "\(ip)/32"
    }

    static func isValidInterfaceName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 15 else { return false }
        return name.range(of: #"^[a-zA-Z0-9_]+$"#, options: .regularExpression) != nil
    }

    private static func filterAssets(_ items: [String], hasGeoAssets: Bool) -> [String] {
        let cleaned = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !hasGeoAssets else { return cleaned }
        return cleaned.filter { !$0.lowercased().hasPrefix("geoip:") && !$0.lowercased().hasPrefix("geosite:") }
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in items where seen.insert(item).inserted {
            out.append(item)
        }
        return out
    }

    static func buildConfig(
        node: VpnNode,
        mode: VpnMode,
        transport: VpnTransportMode,
        rules: VpnRules,
        socksPort: Int = 20808,
        httpPort: Int = 20809,
        subscriptionHost: String? = nil,
        outboundInterface: String? = nil,
        hasGeoAssets: Bool = true,
        tunName: String = "utun42",
        tunGateway: String = "198.19.250.1/30",
        hijackDNS: Bool = false,
        dnsListenPort: Int = 53,
        directDnsOverride: String? = nil
    ) -> [String: Any] {
        let safeInterface = outboundInterface.flatMap { isValidInterfaceName($0) ? $0 : nil }
        let prioDomains = filterAssets(rules.priorityDirectDomains, hasGeoAssets: hasGeoAssets)
        let prioIPs = filterAssets(rules.priorityDirectIPs, hasGeoAssets: hasGeoAssets)
        let proxyDomains = filterAssets(rules.proxyDomains, hasGeoAssets: hasGeoAssets)
        let proxyIPs = filterAssets(rules.proxyIPs, hasGeoAssets: hasGeoAssets)
        let directDomains = filterAssets(rules.directDomains, hasGeoAssets: hasGeoAssets)
        let directIPs = filterAssets(rules.directIPs, hasGeoAssets: hasGeoAssets)

        var bootstrapDomains: [String] = []
        var bootstrapIPs: [String] = []
        if isIPAddress(node.address) {
            bootstrapIPs.append(singleHostCIDR(node.address))
        } else if !node.address.isEmpty {
            bootstrapDomains.append("full:\(node.address)")
        }
        if let subHost = subscriptionHost?.trimmingCharacters(in: .whitespacesAndNewlines), !subHost.isEmpty {
            if isIPAddress(subHost) {
                bootstrapIPs.append(singleHostCIDR(subHost))
            } else {
                bootstrapDomains.append("full:\(subHost)")
            }
        }
        bootstrapDomains = unique(bootstrapDomains)
        bootstrapIPs = unique(bootstrapIPs)

        let sniffing: [String: Any] = [
            "enabled": true,
            "destOverride": ["http", "tls", "quic"],
            "routeOnly": true
        ]

        var inbounds: [[String: Any]] = [
            [
                "tag": "socks-in",
                "listen": "127.0.0.1",
                "port": socksPort,
                "protocol": "socks",
                "settings": ["udp": true, "auth": "noauth"],
                "sniffing": sniffing
            ],
            [
                "tag": "http-in",
                "listen": "127.0.0.1",
                "port": httpPort,
                "protocol": "http",
                "settings": ["allowTransparent": false],
                "sniffing": sniffing
            ]
        ]

        if hijackDNS {
            inbounds.append([
                "tag": "dns-in",
                "listen": "127.0.0.1",
                "port": dnsListenPort,
                "protocol": "dokodemo-door",
                "settings": [
                    "address": VpnDnsParser.defaultFallbackIP,
                    "port": 53,
                    "network": "tcp,udp"
                ]
            ])
        }

        if transport == .tun {
            inbounds.append([
                "tag": "tun-in",
                "protocol": "tun",
                "settings": [
                    "name": tunName,
                    "mtu": 1500,
                    "gateway": [tunGateway],
                    "autoSystemRoutingTable": ["0.0.0.0/0"],
                    "autoOutboundsInterface": safeInterface ?? "auto"
                ],
                "sniffing": sniffing
            ])
        }

        // Stream settings for proxy outbound
        var streamSettings: [String: Any] = [
            "network": node.network,
            "security": node.security
        ]
        if let safeInterface {
            streamSettings["sockopt"] = ["interface": safeInterface]
        }

        switch node.network {
        case "grpc":
            streamSettings["grpcSettings"] = [
                "serviceName": node.serviceName,
                "multiMode": node.grpcMultiMode
            ]
        case "xhttp":
            var xs: [String: Any] = [
                "path": node.path.isEmpty ? "/" : node.path,
                "mode": node.xhttpMode
            ]
            if !node.host.isEmpty { xs["host"] = node.host }
            streamSettings["xhttpSettings"] = xs
        case "ws":
            var ws: [String: Any] = ["path": node.path.isEmpty ? "/" : node.path]
            if !node.host.isEmpty { ws["headers"] = ["Host": node.host] }
            streamSettings["wsSettings"] = ws
        case "httpupgrade":
            var hu: [String: Any] = ["path": node.path.isEmpty ? "/" : node.path]
            if !node.host.isEmpty { hu["host"] = node.host }
            streamSettings["httpupgradeSettings"] = hu
        default:
            break
        }

        if node.security == "reality" {
            streamSettings["realitySettings"] = [
                "serverName": node.sni.isEmpty ? node.address : node.sni,
                "fingerprint": node.fingerprint.isEmpty ? "chrome" : node.fingerprint,
                "publicKey": node.publicKey,
                "shortId": node.shortId,
                "spiderX": node.spiderX
            ]
        } else if node.security == "tls" {
            var tls: [String: Any] = [
                "serverName": node.sni.isEmpty ? node.address : node.sni,
                "allowInsecure": node.allowInsecure
            ]
            if !node.fingerprint.isEmpty { tls["fingerprint"] = node.fingerprint }
            if !node.alpn.isEmpty { tls["alpn"] = node.alpn }
            streamSettings["tlsSettings"] = tls
        }

        var userObj: [String: Any] = [
            "id": node.uuid,
            "encryption": "none"
        ]
        if !node.flow.isEmpty {
            userObj["flow"] = node.flow
        }

        var outbounds: [[String: Any]] = [
            [
                "tag": "proxy",
                "protocol": "vless",
                "settings": [
                    "vnext": [
                        [
                            "address": node.address,
                            "port": node.port,
                            "users": [userObj]
                        ]
                    ]
                ],
                "streamSettings": streamSettings
            ],
            [
                "tag": "direct",
                "protocol": "freedom",
                "streamSettings": [
                    "sockopt": ["domainStrategy": "UseIPv4"]
                ]
            ],
            [
                "tag": "block",
                "protocol": "blackhole"
            ]
        ]
        if hijackDNS {
            outbounds.append([
                "tag": "dns-out",
                "protocol": "dns"
            ])
        }

        // Resolve direct DNS server upfront so hijackDNS routing & dns config stay consistent and loop-free
        let directDnsAddr: String
        if hijackDNS {
            var candidates: [String] = []
            if let override = directDnsOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
                candidates.append(override)
            }
            candidates.append(contentsOf: rules.directDnsServers)
            directDnsAddr = VpnDnsParser.selectUpstreamServer(from: candidates)
        } else {
            directDnsAddr = rules.directDnsServers.first ?? "localhost"
        }

        // Routing rules (evaluated top-down)
        var routingRules: [[String: Any]] = []

        if hijackDNS {
            routingRules.append([
                "type": "field",
                "inboundTag": ["dns-in"],
                "outboundTag": "dns-out"
            ])
            if isIPAddress(directDnsAddr) {
                routingRules.append([
                    "type": "field",
                    "inboundTag": ["dns-internal"],
                    "ip": [singleHostCIDR(directDnsAddr)],
                    "port": "53",
                    "outboundTag": "direct"
                ])
            }
        }

        if rules.blockBitTorrent {
            routingRules.append([
                "type": "field",
                "protocol": ["bittorrent"],
                "outboundTag": "block"
            ])
        }
        if rules.blockSMTP {
            routingRules.append([
                "type": "field",
                "port": "25,465,587",
                "outboundTag": "block"
            ])
        }

        // Anti-loop rules: active VPN node & subscription host always go direct
        if !bootstrapDomains.isEmpty {
            routingRules.append([
                "type": "field",
                "domain": bootstrapDomains,
                "outboundTag": "direct"
            ])
        }
        if !bootstrapIPs.isEmpty {
            routingRules.append([
                "type": "field",
                "ip": bootstrapIPs,
                "outboundTag": "direct"
            ])
        }

        // Explicit priority direct overrides (beat parent domain wildcard proxy rules)
        if !prioDomains.isEmpty {
            routingRules.append([
                "type": "field",
                "domain": prioDomains,
                "outboundTag": "direct"
            ])
        }
        if !prioIPs.isEmpty {
            routingRules.append([
                "type": "field",
                "ip": prioIPs,
                "outboundTag": "direct"
            ])
        }

        switch mode {
        case .direct:
            routingRules.append([
                "type": "field",
                "network": "tcp,udp",
                "outboundTag": "direct"
            ])
        case .global:
            let privateDomains = ["domain:local", "domain:lan", "domain:home.arpa", "full:captive.apple.com"]
            let privateIPs = filterAssets([
                "10.0.0.0/8", "100.64.0.0/10", "172.16.0.0/12", "192.168.0.0/16",
                "127.0.0.0/8", "169.254.0.0/16", "fc00::/7", "fe80::/10", "::1/128",
                "geoip:private"
            ], hasGeoAssets: hasGeoAssets)
            routingRules.append([
                "type": "field",
                "domain": privateDomains,
                "outboundTag": "direct"
            ])
            routingRules.append([
                "type": "field",
                "ip": privateIPs,
                "outboundTag": "direct"
            ])
            if transport == .tun && hijackDNS {
                routingRules.append([
                    "type": "field",
                    "inboundTag": ["tun-in"],
                    "port": "53",
                    "network": "tcp,udp",
                    "outboundTag": "dns-out"
                ])
            }
            routingRules.append([
                "type": "field",
                "network": "tcp,udp",
                "outboundTag": "proxy"
            ])
        case .smart:
            if !proxyDomains.isEmpty {
                routingRules.append([
                    "type": "field",
                    "domain": proxyDomains,
                    "outboundTag": "proxy"
                ])
            }
            if !proxyIPs.isEmpty {
                routingRules.append([
                    "type": "field",
                    "ip": proxyIPs,
                    "outboundTag": "proxy"
                ])
            }
            if !directDomains.isEmpty {
                routingRules.append([
                    "type": "field",
                    "domain": directDomains,
                    "outboundTag": "direct"
                ])
            }
            if !directIPs.isEmpty {
                routingRules.append([
                    "type": "field",
                    "ip": directIPs,
                    "outboundTag": "direct"
                ])
            }
            if transport == .tun && hijackDNS {
                routingRules.append([
                    "type": "field",
                    "inboundTag": ["tun-in"],
                    "port": "53",
                    "network": "tcp,udp",
                    "outboundTag": "dns-out"
                ])
            }
            routingRules.append([
                "type": "field",
                "network": "tcp,udp",
                "outboundTag": "proxy"
            ])
        }

        // DNS config: split DNS for bootstrap + direct domains; explicit upstream IP (never localhost) when hijacking DNS
        var dnsServerEntries: [Any] = []
        var localDnsDomains = bootstrapDomains + prioDomains
        if mode == .smart {
            localDnsDomains += directDomains
        } else if mode == .global {
            localDnsDomains += ["domain:local", "domain:lan", "domain:home.arpa"]
        }
        localDnsDomains = unique(localDnsDomains)
        if !localDnsDomains.isEmpty {
            dnsServerEntries.append([
                "address": directDnsAddr,
                "domains": localDnsDomains,
                "skipFallback": true
            ])
        }
        var effectiveUpstreamDns: [String] = []
        for rawSrv in rules.dnsServers {
            let srv = rawSrv.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !srv.isEmpty else { continue }
            if hijackDNS && isLoopingDnsServer(srv) {
                continue
            }
            effectiveUpstreamDns.append(srv)
            dnsServerEntries.append(srv)
        }
        if hijackDNS && effectiveUpstreamDns.isEmpty {
            dnsServerEntries.append(directDnsAddr)
        } else if dnsServerEntries.isEmpty {
            dnsServerEntries.append("localhost")
        }

        var dnsConfig: [String: Any] = [
            "servers": dnsServerEntries,
            "queryStrategy": rules.queryStrategy.isEmpty ? "UseIPv4" : rules.queryStrategy
        ]
        if hijackDNS {
            dnsConfig["tag"] = "dns-internal"
            dnsConfig["disableFallbackIfMatch"] = true
            let needsGoogleDnsHost = effectiveUpstreamDns.contains { srv in
                if let host = URLComponents(string: srv)?.host?.lowercased() {
                    return host == "dns.google"
                }
                return srv.lowercased() == "dns.google"
            }
            if needsGoogleDnsHost {
                dnsConfig["hosts"] = ["dns.google": ["8.8.8.8", "8.8.4.4"]]
            }
        }

        return [
            "log": [
                "loglevel": "warning",
                "access": "none"
            ],
            "dns": dnsConfig,
            "inbounds": inbounds,
            "outbounds": outbounds,
            "routing": [
                "domainStrategy": "IPIfNonMatch",
                "rules": routingRules
            ]
        ]
    }

    private static func isLoopingDnsServer(_ srv: String) -> Bool {
        if VpnDnsParser.isLoopbackOrReservedDNS(srv) {
            return true
        }
        if let comps = URLComponents(string: srv), let host = comps.host {
            return VpnDnsParser.isLoopbackOrReservedDNS(host)
        }
        return false
    }

    static func buildJSONData(
        node: VpnNode,
        mode: VpnMode,
        transport: VpnTransportMode,
        rules: VpnRules,
        socksPort: Int = 20808,
        httpPort: Int = 20809,
        subscriptionHost: String? = nil,
        outboundInterface: String? = nil,
        hasGeoAssets: Bool = true,
        tunName: String = "utun42",
        tunGateway: String = "198.19.250.1/30",
        hijackDNS: Bool = false,
        dnsListenPort: Int = 53,
        directDnsOverride: String? = nil
    ) throws -> Data {
        let obj = buildConfig(
            node: node,
            mode: mode,
            transport: transport,
            rules: rules,
            socksPort: socksPort,
            httpPort: httpPort,
            subscriptionHost: subscriptionHost,
            outboundInterface: outboundInterface,
            hasGeoAssets: hasGeoAssets,
            tunName: tunName,
            tunGateway: tunGateway,
            hijackDNS: hijackDNS,
            dnsListenPort: dnsListenPort,
            directDnsOverride: directDnsOverride
        )
        return try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    }
}
