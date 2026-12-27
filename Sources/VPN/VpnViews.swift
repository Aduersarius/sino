import SwiftUI

func compactVpnNodeName(_ raw: String) -> String {
    if let idx = raw.range(of: " (")?.lowerBound {
        let head = String(raw[..<idx]).trimmingCharacters(in: .whitespaces)
        if !head.isEmpty { return head }
    }
    return raw
}

struct VpnNetStatusStrip: View {
    @ObservedObject var vpn: VpnManager
    let pal: Palette

    private var dotColor: Color {
        if vpn.busy { return .orange }
        if vpn.connected { return Color(red: 0.16, green: 0.68, blue: 0.45) }
        return .secondary.opacity(0.55)
    }

    var body: some View {
        if vpn.enabled {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text("VPN")
                    .font(Palette.tiny.weight(.semibold))
                    .foregroundStyle(.secondary)
                if vpn.connected, let node = vpn.selectedNode {
                    Text(compactVpnNodeName(node.name))
                        .font(Palette.tiny)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Text(vpn.busy ? "Connecting…" : "Off")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if vpn.connected, let ms = vpn.latencyMs {
                    Text("\(ms) ms")
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if vpn.connected {
                    Text(vpn.transport == .tun ? "TUN" : "Proxy")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
        }
    }
}

struct VpnDetailCard: View {
    @ObservedObject var vpn: VpnManager
    let pal: Palette
    var maxInlineNodes: Int = 6
    var maxNodeHeight: CGFloat = 170

    private var activeColor: Color {
        Color(red: 0.16, green: 0.68, blue: 0.45)
    }

    private func modeTip(_ target: VpnMode) -> String {
        switch target {
        case .smart: return "Split-tunnel: custom/local rules direct, everything else via VPN."
        case .global: return "All traffic via VPN except LAN and bypass domains."
        case .direct: return "All traffic direct (bypass VPN server, keep proxy active)."
        }
    }

    private func modeChip(_ title: String, _ target: VpnMode) -> some View {
        let on = vpn.mode == target
        return Text(title)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(on ? pal.accent.opacity(0.32) : pal.track.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(on ? pal.accent.opacity(0.55) : Color.clear, lineWidth: 0.75))
            .overlay {
                HoverPad(tip: modeTip(target), captureHits: true, onClick: {
                    vpn.setMode(target)
                }, radius: 10)
            }
    }

    private func compactName(_ raw: String) -> String {
        compactVpnNodeName(raw)
    }

    private func compactTag(_ node: VpnNode) -> String {
        switch node.network {
        case "grpc": return "gRPC"
        case "xhttp", "splithttp": return "XHTTP"
        case "ws": return "WS"
        case "httpupgrade": return "HTTP"
        default: return "\(node.port)"
        }
    }

    @ViewBuilder
    private func nodeRow(_ node: VpnNode) -> some View {
        let isSelected = (vpn.selectedNode?.id == node.id)
        let tint = vpn.connected ? activeColor : pal.accent
        HStack(spacing: 6) {
            Circle()
                .fill(isSelected ? tint : .secondary.opacity(0.28))
                .frame(width: 6, height: 6)
            Text(compactName(node.name))
                .font(Palette.body.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(compactTag(node))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(isSelected ? tint : .secondary.opacity(0.75))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? tint.opacity(0.14) : Color.clear)
        )
        .overlay {
            HoverPad(captureHits: true, onClick: {
                guard !vpn.busy else { return }
                vpn.selectNode(node.id)
            })
        }
    }

    var body: some View {
        if vpn.enabled {
            Card("VPN", "lock.shield", pal) {
                if !vpn.binaryReady && (vpn.transport == .proxy || !vpn.tunHelperReady) {
                    Text("Missing Xray in ~/Library/Application Support/Sino/bin")
                        .font(Palette.tiny)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if vpn.transport == .tun && !vpn.tunHelperReady {
                    Text(vpn.tunHelperNeedsUpdate
                         ? "Update TUN helper in Settings → VPN → Runtime."
                         : "Install TUN helper in Settings → VPN → Runtime.")
                        .font(Palette.tiny)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if vpn.transport == .tun, !vpn.connected, let conflict = vpn.conflictingTun {
                    Text("Another TUN (\(conflict)) owns the default route.")
                        .font(Palette.tiny)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let err = vpn.lastError, !err.isEmpty {
                    Text(err)
                        .font(Palette.tiny)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }

                HStack(spacing: 4) {
                    modeChip("Smart", .smart)
                    modeChip("Global", .global)
                    modeChip("Direct", .direct)
                    Spacer(minLength: 4)
                    if vpn.connected, let ms = vpn.latencyMs {
                        Text("\(ms) ms")
                            .font(Palette.tiny.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if vpn.busy {
                        Text("…")
                            .font(Palette.tiny)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(vpn.transport == .tun ? "TUN" : "Proxy")
                            .font(Palette.tiny)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider().padding(.vertical, 2)

                if vpn.nodes.isEmpty {
                    Text("No nodes. Open Settings → VPN.")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                } else if vpn.nodes.count > maxInlineNodes {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(vpn.nodes) { node in
                                nodeRow(node)
                            }
                        }
                    }
                    .frame(maxHeight: maxNodeHeight)
                } else {
                    VStack(spacing: 2) {
                        ForEach(vpn.nodes) { node in
                            nodeRow(node)
                        }
                    }
                }
            } headerTrailing: {
            Text(vpn.busy ? "…" : (vpn.connected ? "Disconnect" : "Connect"))
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(vpn.connected ? activeColor : .primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(vpn.connected ? activeColor.opacity(0.18) : pal.track.opacity(0.85), in: Capsule())
                .overlay {
                    HoverPad(captureHits: true, onClick: {
                        guard !vpn.busy else { return }
                        vpn.toggle()
                    })
                }
            }
        }
    }
}

struct VpnSettingsView: View {
    @ObservedObject var vpn: VpnManager
    let dark: Bool

    private let transportTip = """
    System Proxy: local SOCKS5/HTTP (20808/20809), no admin prompt, auto-restores on quit. Covers browsers & most GUI apps (skips raw UDP and CLI tools).
    TUN (Admin): virtual utun42 (198.19.250.1/30) captures all traffic incl. CLI, games & UDP (keeps 10/8 and 100.64/10 intact). One-time helper install; no admin prompt on connect/disconnect.
    """

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            SettingsGroup { content() }
        }
    }

    private func badge(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(tint ?? .primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background((tint?.opacity(0.14)) ?? Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            group("VPN Module") {
                SettingsRow(title: "Enable VPN in Network panel") {
                    Toggle("", isOn: $vpn.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Routing mode") {
                    Picker("", selection: Binding(
                        get: { vpn.mode },
                        set: { vpn.setMode($0) }
                    )) {
                        ForEach(VpnMode.allCases, id: \.self) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("Smart: split-tunnel rules. Global: all traffic via VPN (except LAN/bypass). Direct: bypass VPN server.")
                }
                Divider().padding(.leading, 14)
                HStack {
                    HStack(spacing: 5) {
                        Text("Transport")
                            .font(Chrome.text)
                            .foregroundStyle(.primary)
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .overlay { HoverPad(tip: transportTip, radius: 9) }
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { vpn.transport },
                        set: { vpn.setTransport($0) }
                    )) {
                        ForEach(VpnTransportMode.allCases, id: \.self) { t in
                            Text(t.title).tag(t)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help(transportTip)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                if vpn.transport == .proxy {
                    Divider().padding(.leading, 14)
                    SettingsRow(title: "Apply macOS system proxy") {
                        Toggle("", isOn: $vpn.applySystemProxy)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                }
            }

            group("Subscription") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("VLESS subscription URL")
                        .font(Chrome.text)
                    HStack(spacing: 8) {
                        TextField("https://example.com/sub/...", text: $vpn.subscriptionURL)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                vpn.saveSubscriptionURL(vpn.subscriptionURL)
                                vpn.refreshSubscription()
                            }
                        Button(vpn.refreshingSub ? "Refreshing…" : "Refresh") {
                            vpn.saveSubscriptionURL(vpn.subscriptionURL)
                            vpn.refreshSubscription()
                        }
                        .disabled(vpn.refreshingSub)
                    }
                    Text("Stored locally in ~/Library/Application Support/Sino/vpn-state.json (0600).")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                Divider().padding(.leading, 14)
                SettingsRow(title: "Active node (\(vpn.nodes.count))") {
                    if vpn.nodes.isEmpty {
                        Text("None")
                            .font(Chrome.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("", selection: Binding(
                            get: { vpn.selectedNode?.id ?? "" },
                            set: { vpn.selectNode($0) }
                        )) {
                            ForEach(vpn.nodes) { n in
                                Text(n.name).tag(n.id)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 280)
                    }
                }
            }

            group("Smart Routing") {
                VStack(alignment: .leading, spacing: 10) {
                    // Bucket tabs
                    HStack(spacing: 6) {
                        ForEach(VpnRuleBucket.allCases) { bucket in
                            let selected = vpn.ruleTab == bucket
                            let count = VpnRulesEditor.count(in: vpn.rules, bucket: bucket)
                            Button {
                                vpn.ruleTab = bucket
                                vpn.ruleError = nil
                            } label: {
                                Text("\(bucket.title) (\(count))")
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(selected ? Chrome.selected(dark) : Chrome.badge(dark).opacity(0.6))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 4)
                        if vpn.rulesDirty && vpn.connected {
                            Button("Apply") { vpn.applyRules() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }

                    // Quick-add input
                    HStack(spacing: 8) {
                        TextField("domain.com, URL, IP/CIDR, geosite:, geoip:", text: $vpn.ruleInput)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { vpn.addRuleFromInput() }
                        Button("Add") { vpn.addRuleFromInput() }
                    }

                    if let err = vpn.ruleError, !err.isEmpty {
                        Text(err)
                            .font(Chrome.caption)
                            .foregroundStyle(.red)
                    }

                    // Filter input
                    TextField("Filter \(vpn.ruleTab.title.lowercased()) rules…", text: $vpn.ruleFilter)
                        .textFieldStyle(.roundedBorder)

                    // Rules list
                    let items = VpnRulesEditor.entries(in: vpn.rules, bucket: vpn.ruleTab, query: vpn.ruleFilter)
                    if items.isEmpty {
                        Text(vpn.ruleFilter.isEmpty ? "No rules in this list." : "No matches for \"\(vpn.ruleFilter)\".")
                            .font(Chrome.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, entry in
                                    if idx > 0 {
                                        Divider().padding(.leading, 8)
                                    }
                                    HStack(spacing: 8) {
                                        Text(entry.displayValue)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 6)
                                        Text(entry.isIP ? "IP" : (entry.value.hasPrefix("geosite:") ? "GEO" : (entry.value.hasPrefix("full:") ? "EXACT" : "DOMAIN")))
                                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        Button {
                                            vpn.removeRule(entry)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 12))
                                                .foregroundStyle(.secondary.opacity(0.75))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Remove rule")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                }
                            }
                        }
                        .frame(maxHeight: 200)
                    }

                    Text("Order: Priority Direct → VPN → Direct → VPN fallback. Direct rules also sync to macOS bypass list.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)

                Divider().padding(.leading, 14)
                SettingsRow(title: "Block SMTP (ports 25, 465, 587)") {
                    Toggle("", isOn: Binding(
                        get: { vpn.rules.blockSMTP },
                        set: { vpn.setBlockSMTP($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Block BitTorrent") {
                    Toggle("", isOn: Binding(
                        get: { vpn.rules.blockBitTorrent },
                        set: { vpn.setBlockBitTorrent($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Raw rules file") {
                    Button("Open vpn-rules.json") { vpn.openRulesFile() }
                }
            }

            group("Runtime") {
                SettingsRow(title: "Xray binary") {
                    HStack(spacing: 8) {
                        badge(
                            vpn.binaryReady ? "Ready" : "Missing",
                            tint: vpn.binaryReady ? Color(red: 0.16, green: 0.68, blue: 0.45) : .orange
                        )
                        Button("Open Folder") { vpn.openBinFolder() }
                    }
                }
                if !vpn.binaryVersion.isEmpty {
                    Divider().padding(.leading, 14)
                    Text(vpn.binaryVersion)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Geo assets (geoip.dat / geosite.dat)") {
                    badge(
                        vpn.hasGeoAssets ? "Installed" : "Not found",
                        tint: vpn.hasGeoAssets ? Color(red: 0.16, green: 0.68, blue: 0.45) : .secondary
                    )
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "TUN helper") {
                    HStack(spacing: 8) {
                        badge(
                            vpn.tunHelperReady ? "Ready" : (vpn.tunHelperNeedsUpdate ? "Update" : "Not installed"),
                            tint: vpn.tunHelperReady ? Color(red: 0.16, green: 0.68, blue: 0.45) : (vpn.tunHelperNeedsUpdate ? .orange : .secondary)
                        )
                        if vpn.tunHelperInstalled {
                            if vpn.tunHelperNeedsUpdate {
                                Button(vpn.tunHelperBusy ? "Working…" : "Update") {
                                    vpn.installTunHelper()
                                }
                                .disabled(vpn.tunHelperBusy || vpn.busy || !vpn.binaryReady)
                            } else {
                                Button("Sync Xray") {
                                    vpn.syncTunCore()
                                }
                                .disabled(vpn.tunHelperBusy || vpn.busy || !vpn.binaryReady)
                                .help("Copy updated local Xray and geo assets into the root-owned TUN helper directory.")
                            }
                            Button("Uninstall") {
                                vpn.uninstallTunHelper()
                            }
                            .disabled(vpn.tunHelperBusy || vpn.busy)
                        } else {
                            Button(vpn.tunHelperBusy ? "Installing…" : "Install") {
                                vpn.installTunHelper()
                            }
                            .disabled(vpn.tunHelperBusy || vpn.busy || !vpn.binaryReady)
                        }
                    }
                }
                if vpn.transport == .tun, !vpn.connected, let conflict = vpn.conflictingTun {
                    Divider().padding(.leading, 14)
                    Text("Warning: \(conflict) already owns the default route. Disconnect it before starting Sino TUN.")
                        .font(Chrome.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }

            group("Status") {
                SettingsRow(title: "Connection") {
                    HStack(spacing: 8) {
                        Text(vpn.statusText)
                            .font(Chrome.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if vpn.connected {
                            Button("Probe") { vpn.probeConnection() }
                        }
                        Button(vpn.busy ? "Working…" : (vpn.connected ? "Disconnect" : "Connect")) {
                            vpn.toggle()
                        }
                        .disabled(vpn.busy || vpn.selectedNode == nil || (vpn.transport == .proxy && !vpn.binaryReady))
                    }
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Exit IP") {
                    badge(vpn.exitIP)
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Local proxy ports") {
                    badge("SOCKS \(vpn.socksPort) · HTTP \(vpn.httpPort)")
                }
                Divider().padding(.leading, 14)
                SettingsRow(title: "Detected uplink") {
                    badge("\(vpn.activeService) · \(vpn.activeInterface ?? "auto")")
                }
                if let err = vpn.lastError, !err.isEmpty {
                    Divider().padding(.leading, 14)
                    Text(err)
                        .font(Chrome.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                }
            }
        }
        .onAppear {
            vpn.refreshBinaryStatus()
            vpn.refreshTunHelperStatus()
            vpn.reloadRules()
        }
    }
}
