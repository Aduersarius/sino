import Foundation

@main
struct VpnCoreTests {
    static func main() {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            if !ok {
                failures += 1
                print("FAIL \(what)")
            }
        }

        // 1. Parse Reality Vision TCP
        let visionURI = "vless://11111111-2222-3333-4444-555555555555@192.0.2.10:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=example.com&fp=chrome&pbk=PUBKEY123&sid=a1b2c3d4&spx=%2F&type=tcp#EU%20Primary"
        let n1 = VpnNode.parse(visionURI)
        check(n1 != nil, "parses Reality Vision URI")
        check(n1?.address == "192.0.2.10", "extracts IPv4 host")
        check(n1?.port == 443, "extracts port 443")
        check(n1?.uuid == "11111111-2222-3333-4444-555555555555", "extracts UUID")
        check(n1?.network == "tcp", "normalizes tcp network")
        check(n1?.security == "reality", "extracts reality security")
        check(n1?.flow == "xtls-rprx-vision", "extracts vision flow")
        check(n1?.sni == "example.com", "extracts sni")
        check(n1?.fingerprint == "chrome", "extracts fingerprint")
        check(n1?.publicKey == "PUBKEY123", "extracts pbk")
        check(n1?.shortId == "a1b2c3d4", "extracts sid")
        check(n1?.spiderX == "/", "decodes spx")
        check(n1?.name == "EU Primary", "decodes fragment name")
        check(n1?.shortProtocolLabel == "Reality · Vision", "label is Reality · Vision")

        // 2. Parse Reality gRPC & XHTTP (splithttp alias)
        let grpcURI = "vless://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@198.51.100.7:2053?type=grpc&mode=multi&serviceName=svc.v1&security=reality&sni=cdn.example.test&pbk=K&sid=01#Backup%20gRPC"
        let n2 = VpnNode.parse(grpcURI)
        check(n2?.network == "grpc", "parses grpc network")
        check(n2?.grpcMultiMode == true, "parses grpc multiMode")
        check(n2?.serviceName == "svc.v1", "parses grpc serviceName")
        check(n2?.fingerprint == "chrome", "defaults reality fp to chrome when omitted")
        check(n2?.shortProtocolLabel == "Reality · gRPC", "label is Reality · gRPC")

        let xhttpURI = "vless://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@203.0.113.5:8443?type=splithttp&mode=packet-up&path=%2Fapi&host=edge.example.test&security=reality&sni=edge.example.test&fp=firefox&pbk=K2#XHTTP%20Edge"
        let n3 = VpnNode.parse(xhttpURI)
        check(n3?.network == "xhttp", "normalizes splithttp to xhttp")
        check(n3?.xhttpMode == "packet-up", "preserves xhttp mode")
        check(n3?.path == "/api", "decodes xhttp path")
        check(n3?.host == "edge.example.test", "extracts xhttp host")
        check(n3?.fingerprint == "firefox", "preserves explicit firefox fp")
        check(n3?.shortProtocolLabel == "Reality · XHTTP", "label is Reality · XHTTP")

        // 3. Invalid inputs & IPv6 host
        check(VpnNode.parse("vmess://invalid") == nil, "rejects non-vless scheme")
        check(VpnNode.parse("vless://@192.0.2.1:443?type=tcp") == nil, "rejects empty uuid")
        check(VpnNode.parse("vless://uuid@192.0.2.1:99999?type=tcp") == nil, "rejects invalid port")
        check(VpnNode.parse("# comment") == nil, "skips comment")
        let v6 = VpnNode.parse("vless://uuid@[2001:db8::1]:8443?security=tls&sni=v6.example.test&type=ws&path=%2Fws&alpn=h2,http/1.1#V6")
        check(v6?.address == "2001:db8::1", "strips brackets from IPv6 host")
        check(v6?.alpn == ["h2", "http/1.1"], "parses comma-separated alpn")

        // 4. Subscription decode (base64 without padding + plain + dedup)
        let plain = [visionURI, grpcURI, visionURI, "not-a-link"].joined(separator: "\n")
        let b64NoPad = Data(plain.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        check(VpnSubscription.decode(plain).count == 2, "plain decode deduplicates and skips junk")
        check(VpnSubscription.decode(b64NoPad).count == 2, "unpadded base64 decode works")

        // 5. Rules partial JSON merges defaults
        let partialJSON = #"{"proxyDomains":["domain:app.example.test"],"blockSMTP":false}"#
        let partialRules = (try? JSONDecoder().decode(VpnRules.self, from: Data(partialJSON.utf8))) ?? .defaultRules
        check(partialRules.proxyDomains == ["domain:app.example.test"], "partial rules keeps custom proxyDomains")
        check(partialRules.blockSMTP == false, "partial rules overrides blockSMTP")
        check(partialRules.blockBitTorrent == true, "partial rules inherits blockBitTorrent default")
        check(partialRules.directIPs.contains("100.64.0.0/10"), "partial rules inherits directIPs default")

        // 6. Proxy parser
        let proxyOut = """
        Enabled: Yes
        Server: 127.0.0.1
        Port: 10809
        Authenticated Proxy Enabled: 0
        """
        let ep = VpnProxyParser.parseEndpoint(proxyOut)
        check(ep == VpnProxyEndpoint(enabled: true, server: "127.0.0.1", port: 10809), "parses enabled proxy endpoint")
        check(VpnProxyParser.parseBypassDomains("There aren't any bypass domains set on Wi-Fi.\n").isEmpty, "parses empty bypass message")
        check(VpnProxyParser.parseBypassDomains("localhost\n*.local\n") == ["localhost", "*.local"], "parses bypass domains")

        // 7. Config builder precedence: anti-loop & priorityDirect beat proxyDomains, geo stripping works
        var rules = VpnRules.defaultRules
        rules.priorityDirectDomains = ["full:sub.app.example.test"]
        rules.proxyDomains = ["domain:app.example.test"]
        rules.directDomains.append("geosite:category-ru")
        rules.directIPs.append("geoip:ru")

        let cfg = VpnConfigBuilder.buildConfig(
            node: n1!,
            mode: .smart,
            transport: .tun,
            rules: rules,
            subscriptionHost: "sub.app.example.test",
            outboundInterface: "en0",
            hasGeoAssets: true
        )
        let inbounds = cfg["inbounds"] as? [[String: Any]] ?? []
        check(inbounds.count == 3, "tun mode produces socks + http + tun inbounds")
        let tunSettings = inbounds.last?["settings"] as? [String: Any]
        check((tunSettings?["gateway"] as? [String]) == ["198.19.250.1/30"], "tun gateway avoids 10/8 and 100.64/10")
        check((tunSettings?["autoOutboundsInterface"] as? String) == "en0", "tun binds outbound interface")

        let routing = cfg["routing"] as? [String: Any]
        let rRules = routing?["rules"] as? [[String: Any]] ?? []
        func firstRuleIndex(matching key: String, value: String) -> Int? {
            rRules.firstIndex { ($0[key] as? [String])?.contains(value) == true }
        }
        let subIdx = firstRuleIndex(matching: "domain", value: "full:sub.app.example.test")
        let nodeIdx = firstRuleIndex(matching: "ip", value: "192.0.2.10/32")
        let proxyIdx = firstRuleIndex(matching: "domain", value: "domain:app.example.test")
        let geoIdx = firstRuleIndex(matching: "domain", value: "geosite:category-ru")
        check(subIdx != nil && proxyIdx != nil && subIdx! < proxyIdx!, "subscription host direct rule precedes wildcard proxy rule")
        check(nodeIdx != nil && proxyIdx != nil && nodeIdx! < proxyIdx!, "active node IP direct rule precedes proxy rule")
        check(proxyIdx != nil && geoIdx != nil && proxyIdx! < geoIdx!, "proxy domain rule precedes geosite direct rule")

        let outbounds = cfg["outbounds"] as? [[String: Any]] ?? []
        let proxyStream = outbounds.first?["streamSettings"] as? [String: Any]
        check((proxyStream?["sockopt"] as? [String: String])?["interface"] == "en0", "proxy outbound binds physical interface")
        let directStream = outbounds.dropFirst().first?["streamSettings"] as? [String: Any]
        let directSockopt = directStream?["sockopt"] as? [String: String]
        check(directSockopt?["interface"] == nil && directSockopt?["domainStrategy"] == "UseIPv4", "direct outbound keeps interface unbound and uses IPv4 domainStrategy")

        // Without geo assets, geoip:/geosite: are stripped cleanly
        let noGeoCfg = VpnConfigBuilder.buildConfig(
            node: n1!,
            mode: .smart,
            transport: .proxy,
            rules: rules,
            hasGeoAssets: false
        )
        let noGeoData = try? JSONSerialization.data(withJSONObject: noGeoCfg)
        let noGeoStr = noGeoData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!noGeoStr.contains("geoip:") && !noGeoStr.contains("geosite:"), "strips geo rules when assets missing")
        let noGeoInbounds = noGeoCfg["inbounds"] as? [[String: Any]] ?? []
        let noGeoOutbounds = noGeoCfg["outbounds"] as? [[String: Any]] ?? []
        check(noGeoInbounds.count == 2, "proxy mode has socks + http inbounds only")
        check(!noGeoInbounds.contains { ($0["tag"] as? String) == "dns-in" }, "proxy mode omits dns-in inbound")
        check(!noGeoOutbounds.contains { ($0["tag"] as? String) == "dns-out" }, "proxy mode omits dns-out outbound")
        check((noGeoInbounds.first?["port"] as? Int) == 20808, "proxy mode defaults socks port to 20808")
        check((noGeoInbounds.dropFirst().first?["port"] as? Int) == 20809, "proxy mode defaults http port to 20809")

        // 7b. DNS parser & TUN DNS hijack loop-free configuration
        check(VpnDnsParser.parseServers("There aren't any DNS Servers set on Wi-Fi.\n").isEmpty, "dns parser handles empty message")
        check(VpnDnsParser.parseServers("192.0.2.53\nnot-an-ip\n2001:db8::53\n") == ["192.0.2.53", "2001:db8::53"], "dns parser keeps valid IPs only")
        check(VpnDnsParser.isLoopbackOrReservedDNS("localhost"), "rejects localhost DNS")
        check(VpnDnsParser.isLoopbackOrReservedDNS("127.0.0.1"), "rejects IPv4 loopback DNS")
        check(VpnDnsParser.isLoopbackOrReservedDNS("127.0.0.53"), "rejects 127/8 DNS")
        check(VpnDnsParser.isLoopbackOrReservedDNS("::1"), "rejects IPv6 loopback DNS")
        check(VpnDnsParser.isLoopbackOrReservedDNS("0:0:0:0:0:0:0:1"), "rejects expanded IPv6 loopback DNS")
        check(VpnDnsParser.isLoopbackOrReservedDNS("198.18.0.2"), "rejects 198.18/15 reserved DNS")
        check(!VpnDnsParser.isLoopbackOrReservedDNS("192.0.2.53"), "accepts RFC 5737 DNS IP")
        check(VpnDnsParser.selectUpstreamServer(from: ["localhost", "127.0.0.1", "192.0.2.53"]) == "192.0.2.53", "selects first safe upstream IP")
        check(VpnDnsParser.selectUpstreamServer(from: ["localhost", "udp://9.9.9.9:53", "::1"]) == "9.9.9.9", "falls back to 9.9.9.9 when only loopback or scheme URL")

        // TUN + hijackDNS with default rules (directDnsServers = ["localhost"]) must NOT emit localhost
        var hijackRules = rules
        hijackRules.directDnsServers = ["localhost"]
        hijackRules.dnsServers.append("127.0.0.1")
        hijackRules.dnsServers.append("https://localhost/dns-query")
        let tunDnsCfg = VpnConfigBuilder.buildConfig(
            node: n1!,
            mode: .smart,
            transport: .tun,
            rules: hijackRules,
            subscriptionHost: "sub.app.example.test",
            outboundInterface: "en0",
            hasGeoAssets: true,
            hijackDNS: true,
            dnsListenPort: 53,
            directDnsOverride: nil
        )
        let tunDnsInbounds = tunDnsCfg["inbounds"] as? [[String: Any]] ?? []
        let dnsIn = tunDnsInbounds.first { ($0["tag"] as? String) == "dns-in" }
        check(dnsIn != nil, "hijackDNS adds dns-in inbound")
        check((dnsIn?["protocol"] as? String) == "dokodemo-door", "dns-in uses dokodemo-door")
        check((dnsIn?["listen"] as? String) == "127.0.0.1" && (dnsIn?["port"] as? Int) == 53, "dns-in binds 127.0.0.1:53")
        let dnsInSettings = dnsIn?["settings"] as? [String: Any]
        check((dnsInSettings?["network"] as? String) == "tcp,udp" && (dnsInSettings?["port"] as? Int) == 53, "dns-in forwards tcp,udp port 53")
        let tunDnsOutbounds = tunDnsCfg["outbounds"] as? [[String: Any]] ?? []
        let dnsOut = tunDnsOutbounds.first { ($0["tag"] as? String) == "dns-out" }
        check(dnsOut != nil && (dnsOut?["protocol"] as? String) == "dns", "hijackDNS adds bare dns-out outbound")
        check((dnsOut?["settings"] as? [String: Any]) == nil, "dns-out omits deprecated settings")
        let tunDnsDirect = tunDnsOutbounds.first { ($0["tag"] as? String) == "direct" }
        check((tunDnsDirect?["settings"] as? [String: Any]) == nil, "direct outbound omits deprecated settings.domainStrategy")
        let tunDnsDirectSock = (tunDnsDirect?["streamSettings"] as? [String: Any])?["sockopt"] as? [String: String]
        check(tunDnsDirectSock?["domainStrategy"] == "UseIPv4", "direct outbound keeps sockopt.domainStrategy")

        let tunDnsBlock = tunDnsCfg["dns"] as? [String: Any] ?? [:]
        check((tunDnsBlock["tag"] as? String) == "dns-internal", "hijackDNS tags internal dns client")
        check((tunDnsBlock["disableFallbackIfMatch"] as? Bool) == true, "hijackDNS enables disableFallbackIfMatch")
        let dnsHosts = tunDnsBlock["hosts"] as? [String: [String]]
        check(dnsHosts?["dns.google"] == ["8.8.8.8", "8.8.4.4"], "hijackDNS adds dns.google bootstrap hosts")
        let dnsServersJson = (try? JSONSerialization.data(withJSONObject: tunDnsBlock["servers"] ?? [])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!dnsServersJson.lowercased().contains("localhost"), "hijackDNS dns.servers contains no localhost")
        check(!dnsServersJson.contains("127.0.0.1"), "hijackDNS dns.servers contains no 127.0.0.1")
        let firstDnsObj = (tunDnsBlock["servers"] as? [Any])?.first as? [String: Any]
        check((firstDnsObj?["address"] as? String) == "9.9.9.9", "hijackDNS coerces localhost directDns to 9.9.9.9")

        let tunDnsRules = (tunDnsCfg["routing"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
        let dnsInRuleIdx = tunDnsRules.firstIndex {
            ($0["inboundTag"] as? [String]) == ["dns-in"] && ($0["outboundTag"] as? String) == "dns-out"
        }
        let dnsInternalRuleIdx = tunDnsRules.firstIndex {
            ($0["inboundTag"] as? [String]) == ["dns-internal"]
                && ($0["ip"] as? [String]) == ["9.9.9.9/32"]
                && ($0["port"] as? String) == "53"
                && ($0["outboundTag"] as? String) == "direct"
        }
        let tunPort53Idx = tunDnsRules.firstIndex {
            ($0["inboundTag"] as? [String]) == ["tun-in"]
                && ($0["port"] as? String) == "53"
                && ($0["network"] as? String) == "tcp,udp"
                && ($0["outboundTag"] as? String) == "dns-out"
        }
        let tunDirectIPIdx = tunDnsRules.firstIndex {
            ($0["ip"] as? [String])?.contains("100.64.0.0/10") == true && ($0["outboundTag"] as? String) == "direct"
        }
        let tunSubIdx = tunDnsRules.firstIndex { ($0["domain"] as? [String])?.contains("full:sub.app.example.test") == true }
        let tunProxyIdx = tunDnsRules.firstIndex { ($0["domain"] as? [String])?.contains("domain:app.example.test") == true }
        let tunGeoIdx = tunDnsRules.firstIndex { ($0["domain"] as? [String])?.contains("geosite:category-ru") == true }
        check(dnsInRuleIdx == 0, "dns-in -> dns-out is first routing rule")
        check(dnsInternalRuleIdx == 1, "dns-internal direct DNS IP rule is second routing rule")
        check(tunSubIdx != nil && tunProxyIdx != nil && tunSubIdx! < tunProxyIdx!, "hijackDNS preserves bootstrap before proxy precedence")
        check(tunProxyIdx != nil && tunGeoIdx != nil && tunProxyIdx! < tunGeoIdx!, "hijackDNS preserves proxy before geosite direct precedence")
        check(tunPort53Idx != nil && tunDirectIPIdx != nil && tunPort53Idx! > tunDirectIPIdx!, "tun-in port 53 hijack runs after directIPs")

        // Explicit directDnsOverride beats localhost directDnsServers; tun+hijackDNS global mode + no geo assets
        let overrideCfg = VpnConfigBuilder.buildConfig(
            node: n1!,
            mode: .global,
            transport: .tun,
            rules: VpnRules(
                priorityDirectDomains: [],
                priorityDirectIPs: [],
                proxyDomains: [],
                proxyIPs: [],
                directDomains: [],
                directIPs: [],
                bypassDomains: [],
                blockSMTP: true,
                blockBitTorrent: true,
                dnsServers: ["localhost"],
                directDnsServers: ["localhost"],
                queryStrategy: "UseIPv4"
            ),
            outboundInterface: "en0",
            hasGeoAssets: false,
            hijackDNS: true,
            directDnsOverride: "192.0.2.53"
        )
        let overrideDns = overrideCfg["dns"] as? [String: Any] ?? [:]
        let overrideFirstDns = (overrideDns["servers"] as? [Any])?.first as? [String: Any]
        check((overrideFirstDns?["address"] as? String) == "192.0.2.53", "directDnsOverride pins explicit upstream DNS IP")
        check(overrideDns["hosts"] == nil, "omits dns.hosts when dns.google not used")
        let overrideRules = (overrideCfg["routing"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
        check(overrideRules.contains {
            ($0["inboundTag"] as? [String]) == ["dns-internal"] && ($0["ip"] as? [String]) == ["192.0.2.53/32"]
        }, "dns-internal bootstrap rule matches directDnsOverride")
        check(overrideRules.contains {
            ($0["inboundTag"] as? [String]) == ["tun-in"] && ($0["port"] as? String) == "53" && ($0["outboundTag"] as? String) == "dns-out"
        }, "global tun+hijackDNS routes tun-in port 53 to dns-out")
        let overrideDnsStr = (try? JSONSerialization.data(withJSONObject: overrideDns["servers"] ?? [])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(!overrideDnsStr.lowercased().contains("localhost"), "empty/localhost dnsServers never emits localhost when hijacking")
        check((overrideDns["servers"] as? [Any])?.contains { ($0 as? String) == "192.0.2.53" } == true, "empty/localhost dnsServers falls back to sanitized directDnsAddr")
        let tunNoHijackCfg = VpnConfigBuilder.buildConfig(node: n1!, mode: .smart, transport: .tun, rules: rules, outboundInterface: "en0", hijackDNS: false)
        let tunNoHijackRules = (tunNoHijackCfg["routing"] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
        check(!tunNoHijackRules.contains { ($0["outboundTag"] as? String) == "dns-out" }, "tun without hijackDNS never references dns-out")
        let proxyDns = noGeoCfg["dns"] as? [String: Any] ?? [:]
        check(proxyDns["tag"] == nil && proxyDns["disableFallbackIfMatch"] == nil && proxyDns["hosts"] == nil, "proxy mode keeps dns block unchanged")

        // 8. Validation helpers
        check(VpnConfigBuilder.isIPv4("192.0.2.1") && !VpnConfigBuilder.isIPv4("999.0.0.1"), "IPv4 validator works")
        check(VpnConfigBuilder.isIPv6("2001:db8::1") && !VpnConfigBuilder.isIPv6("example.com"), "IPv6 validator works")
        check(VpnConfigBuilder.isValidInterfaceName("en0") && !VpnConfigBuilder.isValidInterfaceName("en0;rm"), "interface name validator rejects shell chars")

        // 9. Smart routing rules editor
        check(VpnRulesEditor.normalize("https://sub.example.test/path?a=1")?.value == "domain:sub.example.test", "normalizes full URL to domain rule")
        check(VpnRulesEditor.normalize("*.example.test")?.value == "domain:example.test", "normalizes wildcard to domain rule")
        check(VpnRulesEditor.normalize("full:api.example.test")?.value == "full:api.example.test", "preserves full prefix")
        check(VpnRulesEditor.normalize("geosite:category-ru")?.value == "geosite:category-ru", "preserves geosite prefix")
        check(VpnRulesEditor.normalize("geoip:ru")?.value == "geoip:ru" && VpnRulesEditor.normalize("geoip:ru")?.isIP == true, "preserves geoip prefix as IP")
        check(VpnRulesEditor.normalize("192.0.2.10")?.value == "192.0.2.10/32" && VpnRulesEditor.normalize("192.0.2.10")?.isIP == true, "normalizes bare IPv4 to /32")
        check(VpnRulesEditor.normalize("192.0.2.0/24")?.value == "192.0.2.0/24" && VpnRulesEditor.normalize("192.0.2.0/24")?.isIP == true, "preserves IPv4 CIDR")
        check(VpnRulesEditor.normalize("2001:db8::1")?.value == "2001:db8::1/128" && VpnRulesEditor.normalize("2001:db8::1")?.isIP == true, "normalizes bare IPv6 to /128")
        check(VpnRulesEditor.normalize("bad domain!") == nil, "rejects invalid rule")

        var editRules = VpnRules.defaultRules
        check(VpnRulesEditor.add("example.test", to: .proxy, in: &editRules), "adds proxy domain")
        check(!VpnRulesEditor.add("example.test", to: .proxy, in: &editRules), "deduplicates proxy domain")
        check(VpnRulesEditor.add("corp.example.test", to: .direct, in: &editRules), "adds direct domain")
        check(editRules.bypassDomains.contains("*.corp.example.test"), "syncs bypassDomains for direct domain")
        check(VpnRulesEditor.add("geosite:category-ru", to: .direct, in: &editRules), "adds geosite direct rule")
        check(!editRules.bypassDomains.contains("geosite:category-ru"), "skips geosite in bypassDomains")
        check(VpnRulesEditor.entries(in: editRules, bucket: .direct, query: "corp").count == 1, "filters rule entries by query")
        let directEntry = VpnRuleEntry(bucket: .direct, value: "domain:corp.example.test", isIP: false)
        VpnRulesEditor.remove(directEntry, from: &editRules)
        check(!editRules.directDomains.contains("domain:corp.example.test"), "removes direct domain")
        check(!editRules.bypassDomains.contains("*.corp.example.test"), "removes unreferenced bypass domain")

        if failures == 0 {
            print("vpn core: all checks passed")
        } else {
            print("vpn core: \(failures) failure(s)")
        }
        exit(failures == 0 ? 0 : 1)
    }
}
