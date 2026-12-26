import AppKit
import SwiftUI

extension Dashboard {
    @ViewBuilder
    func gpuSection(_ sec: String) -> some View {
        Card("GPU", "display", pal) {
            HStack {
                Text(snap.gpuName).font(Palette.body)
                Spacer()
                if snap.gpuCores > 0 {
                    Text("\(snap.gpuCores) cores").font(Palette.body).foregroundStyle(.secondary)
                }
            }
            if !snap.gpuVendor.isEmpty {
                HStack {
                    Text("Vendor").font(Palette.body)
                    Spacer()
                    Text(snap.gpuVendor).font(Palette.body).foregroundStyle(.secondary)
                }
            }
            MetricRow("Device", pct0(snap.gpuUsage), snap.gpuUsage, pal)
            MetricRow("Renderer", pct0(snap.gpuRenderer), snap.gpuRenderer, pal)
            MetricRow("Tiler", pct0(snap.gpuTiler), snap.gpuTiler, pal)
            MetricRow(
                "Memory in use",
                bytesGB(snap.gpuMemUsed),
                snap.gpuMemAlloc == 0 ? 0 : Double(snap.gpuMemUsed) / Double(snap.gpuMemAlloc),
                pal
            )
            HStack {
                Text("Allocated").font(Palette.body)
                Spacer()
                Text(bytesGB(snap.gpuMemAlloc > 0 ? snap.gpuMemAlloc : snap.gpuMemTotal))
                    .font(Palette.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    func storageSection(_ sec: String) -> some View {
        switch sec {
        case "activity":
            Card("STORAGE ACTIVITY", "externaldrive.connected.to.line.below", pal) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rate(snap.diskWrite)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                        Text("Write").font(Palette.tiny).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(rate(snap.diskRead)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                        Text("Read").font(Palette.tiny).foregroundStyle(.secondary)
                    }
                }
                NetChart(up: snap.diskWriteHistory, down: snap.diskReadHistory)
                    .frame(height: 48)
                HStack(spacing: 4) {
                    Circle().fill(NetChart.upCol).frame(width: 6, height: 6)
                    Text("Peak Write").font(Palette.tiny).foregroundStyle(.secondary)
                    Text(rate(snap.diskWritePeak)).font(Palette.tiny.monospacedDigit())
                    Spacer()
                    Circle().fill(NetChart.downCol).frame(width: 6, height: 6)
                    Text("Peak Read").font(Palette.tiny).foregroundStyle(.secondary)
                    Text(rate(snap.diskReadPeak)).font(Palette.tiny.monospacedDigit())
                }
            }
        case "volumes":
            Card("VOLUMES", "internaldrive", pal) {
                ForEach(snap.volumes) { v in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(v.name).font(Palette.body)
                        MetricRow("Used", bytesGB(v.total > v.avail ? v.total - v.avail : 0, giB: false), v.usedPct, pal)
                        HStack {
                            Text("\(bytesGB(v.avail, giB: false)) free").font(Palette.tiny).foregroundStyle(.secondary)
                            Spacer()
                            Text(bytesGB(v.total, giB: false)).font(Palette.tiny).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    func netSection(_ sec: String) -> some View {
        switch sec {
        case "chart":
            Card("NETWORK", "network", pal) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rate(snap.netOut)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                        Text("Upload").font(Palette.tiny).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(rate(snap.netIn)).font(.system(size: 15, weight: .semibold).monospacedDigit())
                        Text("Download").font(Palette.tiny).foregroundStyle(.secondary)
                    }
                }
                NetChart(up: snap.netOutHistory, down: snap.netInHistory)
                    .frame(height: 52)
                HStack(spacing: 4) {
                    Circle().fill(NetChart.upCol).frame(width: 6, height: 6)
                    Text("Peak ↑").font(Palette.tiny).foregroundStyle(.secondary)
                    Text(rate(snap.netOutPeak)).font(Palette.tiny.monospacedDigit())
                    Spacer()
                    Circle().fill(NetChart.downCol).frame(width: 6, height: 6)
                    Text("Peak ↓").font(Palette.tiny).foregroundStyle(.secondary)
                    Text(rate(snap.netInPeak)).font(Palette.tiny.monospacedDigit())
                }
            }
        case "wifi":
            if snap.wifi {
                Card("WI-FI", "wifi", pal) {
                    if snap.netSSID != "—" {
                        GeoInfoRow(icon: "wifi", title: "Network", value: snap.netSSID)
                    }
                    let linkParts: [String] = [
                        snap.netRSSI != 0 ? "\(snap.netRSSI) dBm" : nil,
                        snap.netTxRate > 0 ? "\(Int(round(snap.netTxRate))) Mbps" : nil
                    ].compactMap { $0 }
                    if !linkParts.isEmpty {
                        GeoInfoRow(icon: "waveform", title: "Link", value: linkParts.joined(separator: " · "))
                    }
                }
            }
        case "addresses":
            Card("ADDRESSES", "globe", pal) {
                let pubIP = snap.netGeo.publicIPv4 != "—" ? snap.netGeo.publicIPv4 : snap.publicIP
                GeoInfoRow(icon: "globe", title: "Public IP", value: pubIP)
                if snap.netGeo.location != "—" {
                    let locParts = snap.netGeo.location
                        .replacingOccurrences(of: "\n", with: " ")
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && !$0.uppercased().hasPrefix("ZIP:") }
                    let shortLoc = locParts.count >= 3 ? "\(locParts[0]), \(locParts[2])" : locParts.joined(separator: ", ")
                    GeoInfoRow(icon: "mappin.and.ellipse", title: "Location", value: shortLoc)
                }
                GeoInfoRow(icon: "info.circle", title: "Local IP", value: snap.netIPv4)
            } headerTrailing: {
                Button {
                    guard !app.fetchingIP else { return }
                    app.fetchingIP = true
                    app.sampler.refreshPublicIP {
                        app.fetchingIP = false
                    }
                } label: {
                    TimelineView(.animation(minimumInterval: 0.016, paused: !app.fetchingIP)) { tl in
                        let angle: Double = app.fetchingIP ? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8) * 360.0 : 0.0
                        Image(systemName: app.fetchingIP ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(app.fetchingIP ? pal.accent : .secondary)
                            .rotationEffect(.degrees(angle))
                    }
                }
                .buttonStyle(.plain)
                .help("Refresh Public IP & Geolocation")
            }
        case "vpn":
            VpnDetailCard(vpn: VpnManager.shared, pal: pal)
        case "topProc":
            if snap.netTopName != "—" {
                Card("TOP PROCESS", "square.grid.2x2", pal) {
                    HStack(spacing: 5) {
                        icon(snap.netTopIcon)
                        Text(snap.netTopName).font(Palette.body).lineLimit(1)
                        Spacer()
                        Text(rate(snap.netTopBps)).font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    var fanLo: Double {
        let v = snap.fans.map(\.minRPM).min() ?? 2317
        return v > 500 ? v : 2317
    }
    var fanHi: Double {
        let v = snap.fans.map(\.maxRPM).max() ?? 6800
        return v > fanLo ? v : 6800
    }

    func fanModeChip(_ title: String, _ mode: FanMode) -> some View {
        let on = app.fanMode == mode
        return Text(title)
            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(on ? pal.accent.opacity(0.32) : pal.track.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(on ? pal.accent.opacity(0.55) : Color.clear, lineWidth: 0.75))
            .overlay {
                HoverPad(captureHits: true, onClick: {
                    app.setFanMode(mode)
                })
            }
    }

    @ViewBuilder
    func fansSection(_ sec: String) -> some View {
        switch sec {
        case "fans":
            Card("FANS", "fan", pal) {
                if let err = app.fanCtlError {
                    Text(err)
                        .font(Palette.tiny)
                        .foregroundStyle(.red)
                }
                if app.fanMode == .curve {
                    Text(String(format: "Hottest %.0f °C → %.0f RPM", app.hottestTemp(), app.curveTarget()))
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                    FanCurveEditor(
                        points: prefs.fanCurve,
                        rpmLo: fanLo,
                        rpmHi: fanHi,
                        nowTemp: app.hottestTemp(),
                        nowRPM: app.curveTarget(),
                        dark: app.currentScheme == .dark,
                        onChange: { i, t, r in prefs.setCurvePoint(i, temp: t, rpm: r) }
                    )
                    .frame(height: 132)
                } else {
                    Sparkline(values: snap.fanHistory, color: pal.accent)
                        .frame(height: 38)
                        .padding(.bottom, 2)
                    ForEach(snap.fans) { f in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(f.name).font(Palette.body)
                                Spacer()
                                Text("\(Int(f.rpm.rounded())) RPM").font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            if app.fanMode == .manual {
                                FanSlider(
                                    min: f.minRPM > 500 ? f.minRPM : fanLo,
                                    max: f.maxRPM > fanLo ? f.maxRPM : fanHi,
                                    value: app.fanTargets[f.id] ?? f.rpm
                                ) { app.setFanTarget(f.id, $0) }
                                    .frame(height: 18)
                            } else {
                                Bar(f.maxRPM > 0 ? min(1, f.rpm / f.maxRPM) : 0, pal.accent, pal.track)
                            }
                        }
                    }
                }
            } headerTrailing: {
                HStack(spacing: 3) {
                    fanModeChip("Auto", .auto)
                    fanModeChip("Manual", .manual)
                    fanModeChip("Curve", .curve)
                }
            }
        case "sensors":
            if !snap.temps.isEmpty {
                Card("SENSORS", "thermometer", pal) {
                    ForEach(snap.temps) { t in
                        HStack {
                            Text(t.name).font(Palette.body)
                            Spacer()
                            Text(String(format: "%.1f °C", t.c))
                                .font(Palette.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    func batterySection(_ sec: String) -> some View {
        switch sec {
        case "battery":
            Card("BATTERY", "battery.100percent", pal) {
                HStack {
                    Text("Charge").font(Palette.body)
                    Spacer()
                    Text(pct0(snap.battCharge)).font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
                    Bar(snap.battCharge, chargeColor(snap.battCharge), pal.track, charging: snap.charging).frame(width: 52)
                }
                HStack {
                    Text(snap.charging ? "Until Full" : "Time Left").font(Palette.body)
                    Spacer()
                    Text(batteryTimeRemainingText).font(Palette.body).foregroundStyle(.secondary)
                }
                MetricRow("Health", pct0(snap.battHealth), snap.battHealth, pal)
                HStack {
                    Text("Cycles").font(Palette.body)
                    Spacer()
                    Text("\(snap.battCycles)").font(Palette.body).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Power").font(Palette.body)
                    Spacer()
                    Text(snap.charging ? "Charging" : "On battery").font(Palette.body).foregroundStyle(.secondary)
                }
                if snap.systemLoadW > 0 || snap.adapterPowerW > 0 {
                    Divider().padding(.vertical, 2)
                    HStack {
                        Text("System Load").font(Palette.body)
                        Spacer()
                        Text(watts(snap.systemLoadW)).font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    PowerSankeyView(
                        adapterW: snap.adapterPowerW,
                        batteryW: snap.batteryPowerW,
                        systemW: snap.systemLoadW,
                        charging: snap.charging,
                        accent: pal.accent
                    )
                    .frame(height: 92)
                    .padding(.top, 2)
                }
            } headerTrailing: {
                let on = app.lowPowerMode
                HStack(spacing: 3) {
                    Image(systemName: on ? "leaf.fill" : "leaf")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text("Low Power")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(on ? pal.accent : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(on ? pal.accent.opacity(0.18) : pal.track.opacity(0.8), in: Capsule())
                .overlay {
                    HoverPad(
                        tip: on ? "Turn off Low Power Mode" : "Turn on Low Power Mode",
                        captureHits: true,
                        onClick: { app.toggleLowPowerMode() },
                        radius: 12
                    )
                }
            }
        case "energy":
            Card("ENERGY", "bolt.fill", pal) {
                ForEach(snap.energyProcesses) { p in
                    HStack(spacing: 5) {
                        icon(p.icon)
                        HStack(spacing: 4) {
                            Text(p.name).font(Palette.body).lineLimit(1)
                            if p.count > 1 {
                                Text("\(p.count)")
                                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 0.5)
                                    .background(pal.track, in: Capsule())
                            }
                        }
                        Spacer()
                        Text(watts(p.energyW)).font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    func updateBanner(_ ver: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(pal.accent)
            Text("\(ver) available")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            Text(updater.isUpdating ? (updater.updateProgress ?? "Updating…") : "Update")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(updater.isUpdating ? .secondary : pal.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(pal.accent.opacity(updater.isUpdating ? 0.08 : 0.16), in: Capsule())
                .overlay {
                    if !updater.isUpdating {
                        HoverPad(tip: "Download and install \(ver)", captureHits: true, onClick: {
                            updater.performUpdate()
                        }, radius: 10)
                    }
                }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    var toolbar: some View {
        HStack(spacing: 4) {
            ForEach(app.prefs.toolbarOrder, id: \.self) { id in
                if app.prefs.toolbar.contains(id) {
                    toolbarItem(for: id)
                }
            }
            // Settings button permanently pinned on the right
            tool("gearshape.fill", "Settings") { app.openSettings() }
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    func toolbarItem(for id: String) -> some View {
        switch id {
        case "activity":
            tool("waveform.path.ecg", "Activity Monitor") { App.shared.openUtil("Activity Monitor") }
        case "terminal":
            tool("terminal.fill", "Terminal") { App.shared.openUtil("Terminal") }
        case "interval":
            Text(intervalLabel)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.primary.opacity(0.8))
                .frame(maxWidth: .infinity)
                .frame(height: 20)
                .background(pal.track, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay { HoverPad(tip: "Refresh: \(intervalLabel) — click to cycle") }
                .overlay { ClickPad(action: { App.shared.cycleInterval() }) }
                .accessibilityAddTraits(.isButton)
        case "theme":
            tool(themeIcon, "Theme") { App.shared.cycleTheme() }
        case "awake":
            awakeTool
        case "app1":
            customTool(1)
        case "app2":
            customTool(2)
        case "app3":
            customTool(3)
        default:
            EmptyView()
        }
    }

    func customTool(_ slot: Int) -> some View {
        let path = app.prefs.customAppPath(slot: slot)
        let tip = path.isEmpty ? "Set toolbar app" : app.prefs.customAppName(slot: slot)
        return Group {
            if let img = app.prefs.customAppIcon(slot: slot) {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: 14, height: 14)
            } else {
                Image(systemName: "plus.app")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pal.track))
        .overlay { HoverPad(tip: tip) }
        .overlay { ClickPad(action: { App.shared.openCustomApp(slot: slot) }) }
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Choose App…") {
                App.shared.hideDrop()
                DispatchQueue.main.async { self.app.prefs.pickCustomApp(slot: slot) }
            }
            if !path.isEmpty {
                Button("Clear", role: .destructive) { app.prefs.clearCustomApp(slot: slot) }
            }
        }
    }

    var intervalLabel: String {
        let v = app.prefs.interval
        return v < 1 ? String(format: "%.1fs", v) : String(format: "%.0fs", v)
    }

    var themeIcon: String {
        switch app.theme {
        case "light": return "sun.max.fill"
        case "dark": return "moon.fill"
        default: return "laptopcomputer"
        }
    }

    var awakeTool: some View {
        let active = app.isAwakeActive
        let tip: String
        if active {
            let mode = app.prefs.preventLidSleep ? " (clamshell)" : ""
            if let rem = app.awakeRemainingSeconds {
                let h = rem / 3600
                let m = (rem % 3600) / 60
                let s = rem % 60
                let tStr = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
                tip = "Awake\(mode): \(tStr) remaining (right-click options)"
            } else {
                tip = "Awake\(mode): Indefinite (right-click options)"
            }
        } else {
            tip = "Prevent Sleep (right-click for timer / options)"
        }
        return Image(systemName: active ? "cup.and.saucer.fill" : "cup.and.saucer")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(active ? pal.accent : Color.primary.opacity(0.75))
            .frame(maxWidth: .infinity)
            .frame(height: 20)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? pal.accent.opacity(0.18) : pal.track)
            )
            .overlay { HoverPad(tip: tip, selected: active) }
            .overlay { ClickPad(action: { app.toggleAwake(source: "menu chip") }) }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Awake mode")
            .contextMenu {
                if active {
                    Button("Deactivate") {
                        app.stopAwake()
                    }
                    Divider()
                } else {
                    Button("Keep Awake Indefinitely") {
                        app.startAwake(duration: nil)
                    }
                }
                Menu("Keep Awake For…") {
                    Button("15 minutes") { app.startAwake(duration: 15 * 60) }
                    Button("30 minutes") { app.startAwake(duration: 30 * 60) }
                    Button("1 hour") { app.startAwake(duration: 60 * 60) }
                    Button("2 hours") { app.startAwake(duration: 2 * 60 * 60) }
                    Button("4 hours") { app.startAwake(duration: 4 * 60 * 60) }
                    Button("8 hours") { app.startAwake(duration: 8 * 60 * 60) }
                }
                Divider()
                Toggle("Prevent Display Sleep", isOn: Binding(
                    get: { app.preventDisplaySleep },
                    set: { app.setPreventDisplaySleep($0) }
                ))
                Toggle("Prevent Lid-Close Sleep", isOn: Binding(
                    get: { app.prefs.preventLidSleep },
                    set: { app.setPreventLidSleep($0) }
                ))
            }
    }

    func tool(_ name: String, _ tip: String, selected: Bool = false, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Image(systemName: name)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint ?? (selected ? pal.accent : Color.primary.opacity(0.75)))
            .frame(maxWidth: .infinity)
            .frame(height: 20)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? pal.accent.opacity(0.12) : pal.track)
            )
            .overlay { HoverPad(tip: tip, selected: selected) }
            .overlay { ClickPad(action: action) }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(tip)
    }

    func icon(_ img: NSImage?) -> some View {
        Group {
            if let img { Image(nsImage: img).resizable() }
            else { Image(systemName: "app.fill").resizable() }
        }
        .frame(width: 14, height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
