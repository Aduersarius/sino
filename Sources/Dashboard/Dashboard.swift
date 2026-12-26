import AppKit
import SwiftUI

struct Dashboard: View {
    @ObservedObject var app: App
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var updater = Updater.shared
    var mode: Kind = .main
    enum Kind { case main, detail }
    var snap: Snapshot { app.sampler.snap }
    var pal: Palette { Palette(scheme: app.currentScheme, prefs: app.prefs) }

    var body: some View {
        let isWide = mode == .main && prefs.dropLayout == "v2"
        ZStack(alignment: .top) {
            Group {
                if mode == .main {
                    if prefs.dropLayout == "v2" { v2Pane } else { mainColumn }
                }
                else { sideColumn }
            }
            .padding(6)
        }
        .frame(width: isWide ? Self.v2Width : 268)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .background {
            ZStack {
                Frost(material: app.prefs.frostMaterial, behind: app.prefs.frostBehind)
                if app.prefs.frostTint > 0 {
                    Color(nsColor: app.prefs.nsColor("tint", fallback: .black))
                        .opacity(app.prefs.frostTint)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .preferredColorScheme(pal.scheme)
    }

    var mainColumn: some View {
        VStack(spacing: 4) {
            ForEach(app.prefs.dropOrder, id: \.self) { id in
                if id == "toolbar" {
                    if prefs.updateBanner, let ver = updater.availableVersion {
                        updateBanner(ver)
                    }
                    if shown(id) {
                        toolbar
                    }
                } else if shown(id) {
                    mainCard(for: id)
                }
            }
        }
        .frame(width: 256)
    }

    @ViewBuilder
    func mainCard(for id: String) -> some View {
        switch id {
        case "cpu":
            Card("CPU", "cpu", pal, panel: .cpu, active: app.panel == .cpu) {
                Sparkline(values: snap.cpuHistory, color: pal.accent)
                    .frame(height: 22)
                    .padding(.bottom, 1)
                let u = max(0, snap.cpuUser)
                let s = max(0, snap.cpuSystem)
                CPULoadBar(user: u, system: s, accent: NSColor(pal.accent), track: NSColor(pal.track))
                    .frame(height: 8)
            } headerTrailing: {
                HStack(spacing: 6) {
                    HStack(spacing: 2) {
                        Text("MIN").foregroundStyle(.secondary.opacity(0.65))
                        AnimatingIntText(value: snap.cpuMin * 100, font: .system(size: 8.5, weight: .semibold).monospacedDigit(), color: .secondary)
                        Text("%").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 2) {
                        Text("AVG").foregroundStyle(.secondary.opacity(0.65))
                        AnimatingIntText(value: snap.cpuAvg * 100, font: .system(size: 8.5, weight: .semibold).monospacedDigit(), color: .secondary)
                        Text("%").foregroundStyle(.secondary)
                    }
                    HStack(spacing: 2) {
                        Text("MAX").foregroundStyle(.secondary.opacity(0.65))
                        AnimatingIntText(value: snap.cpuMax * 100, font: .system(size: 8.5, weight: .semibold).monospacedDigit(), color: .secondary)
                        Text("%").foregroundStyle(.secondary)
                    }
                }
                .animation(pal.anim, value: snap.cpuAvg)
                .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
            }
        case "ram":
            Card("RAM", "memorychip", pal, panel: .ram, active: app.panel == .ram) {
                Bar(snap.ramPressure, pal.accent, pal.track).padding(.bottom, 1)
                HStack {
                    Text("Pressure").font(Palette.body)
                    Spacer()
                    Text(pct0(snap.ramPressure)).font(Palette.body).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Used").font(Palette.body)
                    Spacer()
                    Text("\(bytesGB(snap.ramUsed)) / \(bytesGB(snap.ramTotal))").font(Palette.body).foregroundStyle(.secondary)
                }
                if snap.ramSwapTotal > 0 {
                    HStack {
                        Text("Swap").font(Palette.body)
                        Spacer()
                        Text("\(bytesGB(snap.ramSwapUsed)) / \(bytesGB(snap.ramSwapTotal))").font(Palette.body).foregroundStyle(.secondary)
                    }
                }
            }
        case "gpu":
            Card("GPU", "display", pal, panel: .gpu, active: app.panel == .gpu) {
                Text(snap.gpuName).font(Palette.body)
                Bar(snap.gpuUsage, pal.accent, pal.track)
                HStack {
                    Text(pct0(snap.gpuUsage)).font(Palette.body).foregroundStyle(.secondary)
                    Spacer()
                }
            }
        case "storage":
            Card("STORAGE", "internaldrive", pal, panel: .storage, active: app.panel == .storage) {
                HStack {
                    Text(snap.diskName).font(Palette.body)
                    Spacer()
                    Image(systemName: "heart.fill").foregroundStyle(.pink).font(.system(size: 11))
                }
                Bar(snap.diskUsedPct, pal.accent, pal.track)
                HStack {
                    Text("\(bytesGB(snap.diskAvail, giB: false)) available").font(Palette.body)
                    Spacer()
                    Text(pct0(snap.diskUsedPct)).font(Palette.body).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Write \(rate(snap.diskWrite))").font(Palette.tiny).foregroundStyle(NetChart.upCol)
                    Spacer()
                    Text("Read \(rate(snap.diskRead))").font(Palette.tiny).foregroundStyle(NetChart.downCol)
                }
            }
        case "net":
            Card("NETWORK", "network", pal, panel: .net, active: app.panel == .net) {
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
                    .frame(height: 36)
                VpnNetStatusStrip(vpn: VpnManager.shared, pal: pal)
            }
        case "fans":
            if !snap.fans.isEmpty {
                Card("FANS", "fan", pal, panel: .fans, active: app.panel == .fans) {
                    ForEach(snap.fans) { f in
                        HStack {
                            Text(f.name).font(Palette.body)
                            Spacer()
                            Text("\(Int(f.rpm.rounded())) RPM")
                                .font(Palette.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Bar(f.maxRPM > 0 ? min(1, f.rpm / f.maxRPM) : 0, pal.accent, pal.track)
                                .frame(width: 52)
                        }
                    }
                }
            }
        case "battery":
            Card("BATTERY", "battery.100percent", pal, panel: .battery, active: app.panel == .battery) {
                HStack {
                    Text("Charge").font(Palette.body)
                    Spacer()
                    Text(pct0(snap.battCharge)).font(Palette.body).foregroundStyle(.secondary)
                    Bar(snap.battCharge, chargeColor(snap.battCharge), pal.track, charging: snap.charging).frame(width: 52)
                }
                HStack {
                    Text(snap.charging ? "Until Full" : "Time Left").font(Palette.body)
                    Spacer()
                    Text(batteryTimeRemainingText).font(Palette.body).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Battery Cycles").font(Palette.body)
                    Spacer()
                    Text("\(snap.battCycles)").font(Palette.body).foregroundStyle(.secondary)
                }
                if snap.systemLoadW > 0 || snap.adapterPowerW > 0 {
                    HStack {
                        Text("System Load").font(Palette.body)
                        Spacer()
                        Text(watts(snap.systemLoadW)).font(Palette.body.monospacedDigit()).foregroundStyle(.secondary)
                    }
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
        default:
            EmptyView()
        }
    }

    var batteryTimeRemainingText: String {
        if snap.charging {
            if snap.battMinutesRemaining > 0 {
                return formatMinutes(snap.battMinutesRemaining)
            }
            return snap.battCharge >= 0.99 ? "Charged" : "Charging…"
        }
        if snap.battMinutesRemaining > 0 {
            return formatMinutes(snap.battMinutesRemaining)
        }
        return "Calculating…"
    }

    func shown(_ id: String) -> Bool { app.prefs.drop.contains(id) }

    var sideColumn: some View {
        ZStack(alignment: .top) {
            Group {
                switch app.panel {
                case .cpu:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["cpu"] ?? ["cores", "procs", "gpu"], id: \.self) { sec in
                            if app.prefs.isSideVisible("cpu", sec) {
                                cpuSection(sec)
                            }
                        }
                    }
                case .ram:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["ram"] ?? ["memory", "procs"], id: \.self) { sec in
                            if app.prefs.isSideVisible("ram", sec) {
                                ramSection(sec)
                            }
                        }
                    }
                case .gpu:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["gpu"] ?? ["gpu"], id: \.self) { sec in
                            if app.prefs.isSideVisible("gpu", sec) {
                                gpuSection(sec)
                            }
                        }
                    }
                case .storage:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["storage"] ?? ["activity", "volumes"], id: \.self) { sec in
                            if app.prefs.isSideVisible("storage", sec) {
                                storageSection(sec)
                            }
                        }
                    }
                case .net:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["net"] ?? ["chart", "vpn", "addresses", "wifi", "topProc"], id: \.self) { sec in
                            if app.prefs.isSideVisible("net", sec) {
                                netSection(sec)
                            }
                        }
                    }
                case .fans:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["fans"] ?? ["fans", "sensors"], id: \.self) { sec in
                            if app.prefs.isSideVisible("fans", sec) {
                                fansSection(sec)
                            }
                        }
                    }
                case .battery:
                    VStack(spacing: 4) {
                        ForEach(app.prefs.sideOrder["battery"] ?? ["battery", "energy"], id: \.self) { sec in
                            if app.prefs.isSideVisible("battery", sec) {
                                batterySection(sec)
                            }
                        }
                    }
                case nil: EmptyView()
                }
            }
            .id(app.panel)
            .transition(.opacity)
        }
        .frame(width: 256)
        .animation(.easeOut(duration: 0.11), value: app.panel)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    func cpuSection(_ sec: String) -> some View {
        switch sec {
        case "cores":
            Card("CPU CORES", "cpu", pal) {
                let pCores = snap.cores.filter { $0.name.contains("Performance") }
                let eCores = snap.cores.filter { $0.name.contains("Efficiency") }
                let maxCol = max(1, min(max(pCores.count, eCores.count), 6))
                let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: maxCol)

                if !pCores.isEmpty || !eCores.isEmpty {
                    if !pCores.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("PERFORMANCE (%)")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: cols, spacing: 6) {
                                ForEach(pCores) { c in
                                    CoreGaugeCell(core: c, accent: pal.accent, track: pal.track)
                                }
                            }
                        }
                    }
                    if !eCores.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("EFFICIENCY (%)")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: cols, spacing: 6) {
                                ForEach(eCores) { c in
                                    CoreGaugeCell(core: c, accent: Color(red: 0.20, green: 0.78, blue: 0.45), track: pal.track)
                                }
                            }
                        }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: min(snap.cores.count, 4)), spacing: 6) {
                        ForEach(snap.cores) { c in
                            CoreGaugeCell(core: c, accent: pal.accent, track: pal.track)
                        }
                    }
                }
            }
        case "procs":
            Card("CPU USAGE", "square.grid.2x2", pal) {
                let count = app.prefs.cpuProcCount
                let procs = Array(snap.processes.prefix(count))
                VStack(spacing: 4) {
                    ForEach(procs) { p in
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
                            let cpuVal = app.prefs.cpuProcMode == "perCore" ? p.cpu : (p.cpu / Double(app.sampler.totalCores))
                            AnimatingPct1Text(
                                value: cpuVal,
                                font: Palette.body.monospacedDigit(),
                                color: .secondary
                            )
                            .animation(pal.anim, value: cpuVal)
                        }
                        .frame(height: 18)
                        .transition(.opacity)
                    }
                    if procs.count < count {
                        ForEach(0..<(count - procs.count), id: \.self) { _ in
                            HStack(spacing: 5) {
                                Color.clear.frame(width: 14, height: 14)
                                Text("—").font(Palette.body).foregroundStyle(.tertiary)
                                Spacer()
                                Text("—").font(Palette.body.monospacedDigit()).foregroundStyle(.tertiary)
                            }
                            .frame(height: 18)
                        }
                    }
                }
                .animation(pal.snappyAnim, value: procs.map(\.id))
            }
        case "gpu":
            Card("GPU", "display", pal) {
                Text(snap.gpuName).font(Palette.body)
                Bar(snap.gpuUsage, pal.accent, pal.track)
                HStack {
                    Text("Usage").font(Palette.body)
                    Spacer()
                    Text(pct0(snap.gpuUsage)).font(Palette.body).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Memory").font(Palette.body)
                    Spacer()
                    Text(bytesGB(snap.gpuMemUsed)).font(Palette.body).foregroundStyle(.secondary)
                }
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    func ramSection(_ sec: String) -> some View {
        switch sec {
        case "memory":
            Card("MEMORY", "memorychip", pal) {
                Sparkline(values: snap.ramHistory, color: pal.accent)
                    .frame(height: 38)
                Bar(snap.ramPressure, pal.accent, pal.track)
                HStack {
                    Text("Pressure").font(Palette.tiny).foregroundStyle(.secondary)
                    Spacer()
                    Text(pct0(snap.ramPressure)).font(Palette.tiny.monospacedDigit()).foregroundStyle(.secondary)
                }
                Divider().padding(.vertical, 2)
                MetricRow("Used", bytesGB(snap.ramUsed), snap.ramTotal == 0 ? 0 : Double(snap.ramUsed) / Double(snap.ramTotal), pal)
                MetricRow("Wired", bytesGB(snap.ramWired), snap.ramTotal == 0 ? 0 : Double(snap.ramWired) / Double(snap.ramTotal), pal)
                MetricRow("Compressed", bytesGB(snap.ramCompressed), snap.ramTotal == 0 ? 0 : Double(snap.ramCompressed) / Double(snap.ramTotal), pal)
                MetricRow(
                    "Free",
                    bytesGB(snap.ramTotal > snap.ramUsed ? snap.ramTotal - snap.ramUsed : 0),
                    snap.ramTotal == 0 ? 0 : Double(snap.ramTotal > snap.ramUsed ? snap.ramTotal - snap.ramUsed : 0) / Double(snap.ramTotal),
                    pal
                )
                MetricRow(
                    "Swap",
                    "\(bytesGB(snap.ramSwapUsed)) / \(bytesGB(snap.ramSwapTotal))",
                    snap.ramSwapTotal == 0 ? 0 : Double(snap.ramSwapUsed) / Double(snap.ramSwapTotal),
                    pal
                )
            }
        case "procs":
            Card("PROCESSES", "square.grid.2x2", pal, fillHeader: true) {
                let count = app.prefs.ramProcCount
                let q = app.procQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                let pool: [ProcSample] = {
                    var list = snap.memProcesses.filter { !app.killedIds.contains($0.id) }
                    let liveIds = Set(list.map(\.id))
                    for g in app.vanishGhosts.values where !liveIds.contains(g.id) {
                        list.append(g)
                    }
                    list.sort { $0.mem > $1.mem }
                    return list
                }()
                let filtered = q.isEmpty ? pool : pool.filter { $0.name.localizedCaseInsensitiveContains(q) }
                let procs = Array(filtered.prefix(count))
                VStack(spacing: 4) {
                    ForEach(procs) { p in
                        ZStack {
                            HStack(spacing: 5) {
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
                                    AnimatingGBText(
                                        bytes: Double(p.mem),
                                        font: Palette.body.monospacedDigit(),
                                        color: .secondary
                                    )
                                    .animation(pal.anim, value: p.mem)
                                }
                                .opacity(app.vanish[p.id] == nil ? 1 : 0)
                                ProcessKillButton(process: p, app: app, pal: pal)
                            }
                            if let start = app.vanish[p.id] {
                                ThanosDust(seed: Int(p.id), start: start)
                            }
                        }
                        .frame(height: 18)
                        .transition(.opacity)
                    }
                    if procs.count < count {
                        ForEach(0..<(count - procs.count), id: \.self) { _ in
                            HStack(spacing: 5) {
                                Color.clear.frame(width: 14, height: 14)
                                Text("—").font(Palette.body).foregroundStyle(.tertiary)
                                Spacer()
                                Text("—").font(Palette.body.monospacedDigit()).foregroundStyle(.tertiary)
                                Color.clear.frame(width: 18, height: 18)
                            }
                            .frame(height: 18)
                        }
                    }
                }
                .animation(pal.snappyAnim, value: procs.map(\.id))
            } headerTrailing: {
                ProcSearchField(pal: pal)
            }
        default:
            EmptyView()
        }
    }

}
