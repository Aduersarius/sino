import SwiftUI

extension Dashboard {
    static let v2Width: CGFloat = 780
    static let v2InnerWidth: CGFloat = 768
    private static let v2Col1Width: CGFloat = 250
    private static let v2Col2Width: CGFloat = 250
    private static let v2Col3Width: CGFloat = 256

    var v2Pane: some View {
        VStack(spacing: 6) {
            if prefs.updateBanner, let ver = updater.availableVersion {
                updateBanner(ver)
            }
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 6) {
                    v2CpuCard
                    v2TopCpuCard
                    v2GpuCard
                    v2StorageCard
                }
                .frame(width: Self.v2Col1Width)
                .frame(maxHeight: .infinity, alignment: .top)

                VStack(spacing: 6) {
                    v2RamCard
                    v2TopRamCard
                    v2SensorsCard(fillHeight: snap.fans.isEmpty)
                    if !snap.fans.isEmpty {
                        v2FansCard
                    }
                }
                .frame(width: Self.v2Col2Width)
                .frame(maxHeight: .infinity, alignment: .top)

                VStack(spacing: 6) {
                    v2NetCard
                    v2ConnectivityCard
                    V2VpnSlot(app: app, pal: pal)
                    v2BatteryCard
                    v2Toolbar
                }
                .frame(width: Self.v2Col3Width)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: Self.v2InnerWidth)
    }

    // MARK: - Column 1: Compute & Storage

    private var v2CpuCard: some View {
        Card("CPU", "cpu", pal) {
            Sparkline(values: snap.cpuHistory, color: pal.accent)
                .frame(height: 36)
                .padding(.bottom, 1)
            CPULoadBar(
                user: max(0, snap.cpuUser),
                system: max(0, snap.cpuSystem),
                accent: NSColor(pal.accent),
                track: NSColor(pal.track)
            )
            .frame(height: 7)
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Circle().fill(pal.accent).frame(width: 5, height: 5)
                    Text("User \(pct0(snap.cpuUser))")
                }
                HStack(spacing: 3) {
                    Circle().fill(pal.accent.opacity(0.45)).frame(width: 5, height: 5)
                    Text("Sys \(pct0(snap.cpuSystem))")
                }
                Spacer(minLength: 2)
                Text("Idle \(pct0(max(0, 1 - snap.cpuUser - snap.cpuSystem)))")
                    .foregroundStyle(.secondary.opacity(0.75))
            }
            .font(Palette.tiny.monospacedDigit())
            .foregroundStyle(.secondary)
            if !snap.cores.isEmpty {
                Divider().padding(.vertical, 2)
                v2CoreGrid
            }
        } headerTrailing: {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    Text("MIN").foregroundStyle(.secondary.opacity(0.65))
                    Text("\(Int(round(snap.cpuMin * 100)))%").foregroundStyle(.secondary)
                }
                HStack(spacing: 2) {
                    Text("AVG").foregroundStyle(.secondary.opacity(0.65))
                    Text("\(Int(round(snap.cpuAvg * 100)))%").foregroundStyle(.secondary)
                }
                HStack(spacing: 2) {
                    Text("MAX").foregroundStyle(.secondary.opacity(0.65))
                    Text("\(Int(round(snap.cpuMax * 100)))%").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
        }
    }

    @ViewBuilder
    private var v2CoreGrid: some View {
        let pCores = snap.cores.filter { $0.name.contains("Performance") }
        let eCores = snap.cores.filter { $0.name.contains("Efficiency") }
        let maxCount = max(pCores.count, eCores.count)
        if !pCores.isEmpty || !eCores.isEmpty {
            let ringSize: CGFloat = maxCount > 6 ? 22 : 26
            VStack(alignment: .leading, spacing: 5) {
                if !pCores.isEmpty {
                    let pCols = Array(repeating: GridItem(.flexible(), spacing: 3), count: max(1, min(pCores.count, 8)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("PERF")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.8))
                        LazyVGrid(columns: pCols, spacing: 4) {
                            ForEach(pCores) { c in
                                V2CoreCell(core: c, size: ringSize, accent: pal.accent, track: pal.track)
                            }
                        }
                    }
                }
                if !eCores.isEmpty {
                    let eCols = Array(repeating: GridItem(.flexible(), spacing: 3), count: max(1, min(eCores.count, 8)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("EFF")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.8))
                        LazyVGrid(columns: eCols, spacing: 4) {
                            ForEach(eCores) { c in
                                V2CoreCell(core: c, size: ringSize, accent: Color(red: 0.20, green: 0.78, blue: 0.45), track: pal.track)
                            }
                        }
                    }
                }
            }
        } else {
            let colCount = max(4, min(snap.cores.count, 8))
            let ringSize: CGFloat = colCount > 6 ? 22 : 26
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: colCount), spacing: 4) {
                ForEach(snap.cores) { c in
                    V2CoreCell(core: c, size: ringSize, accent: pal.accent, track: pal.track)
                }
            }
        }
    }

    private var v2TopCpuCard: some View {
        Card("TOP CPU", "bolt.horizontal.circle", pal) {
            let totalCount = max(3, prefs.cpuProcCount)
            let procs = Array(snap.processes.prefix(totalCount))
            let visibleSlots = min(totalCount, 6)
            let list = VStack(spacing: 3) {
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
                        Spacer(minLength: 4)
                        let cpuVal = prefs.cpuProcMode == "perCore" ? p.cpu : (p.cpu / Double(app.sampler.totalCores))
                        Text(pct1(cpuVal))
                            .font(Palette.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: 17)
                }
                if procs.count < visibleSlots {
                    ForEach(0..<(visibleSlots - procs.count), id: \.self) { _ in
                        HStack(spacing: 5) {
                            Color.clear.frame(width: 14, height: 14)
                            Text("—").font(Palette.body).foregroundStyle(.tertiary)
                            Spacer()
                            Text("—").font(Palette.body.monospacedDigit()).foregroundStyle(.tertiary)
                        }
                        .frame(height: 17)
                    }
                }
            }

            if totalCount > 6 {
                ScrollView { list }
                    .frame(maxHeight: 120)
            } else {
                list
            }
            let cores = Double(max(1, app.sampler.totalCores))
            let procSum = snap.processes.reduce(0.0) { $0 + $1.cpu } / cores
            let other = max(0, (snap.cpuUser + snap.cpuSystem) - procSum)
            if other >= 0.08 {
                Divider().padding(.vertical, 1)
                HStack(spacing: 5) {
                    Image(systemName: "cpu")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                    Text("Kernel / Other")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(pct1(prefs.cpuProcMode == "perCore" ? other * cores : other))
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(height: 15)
            }
        } headerTrailing: {
            let isPerCore = prefs.cpuProcMode == "perCore"
            Text(isPerCore ? "Core" : "Total")
                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(pal.track.opacity(0.85), in: Capsule())
                .overlay {
                    HoverPad(
                        tip: isPerCore ? "Showing per-core % — click for total CPU %" : "Showing total CPU % — click for per-core %",
                        captureHits: true,
                        onClick: { prefs.setCpuProcMode(isPerCore ? "total" : "perCore") },
                        radius: 10
                    )
                }
        }
    }

    private var v2GpuCard: some View {
        Card("GPU", "display", pal) {
            HStack(spacing: 6) {
                Text(snap.gpuName).font(Palette.body).lineLimit(1)
                Spacer(minLength: 4)
                Text(pct0(snap.gpuUsage))
                    .font(Palette.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Bar(snap.gpuUsage, pal.accent, pal.track)
            HStack(spacing: 8) {
                v2InlineStat("Render", pct0(snap.gpuRenderer))
                v2InlineStat("Tiler", pct0(snap.gpuTiler))
                Spacer(minLength: 2)
                if snap.gpuMemUsed > 0 || snap.gpuMemAlloc > 0 {
                    let memTotal = snap.gpuMemAlloc > 0 ? snap.gpuMemAlloc : snap.gpuMemTotal
                    let usedVal = bytesGB(snap.gpuMemUsed).replacingOccurrences(of: " GB", with: "")
                    Text(memTotal > 0 ? "\(usedVal) / \(bytesGB(memTotal))" : bytesGB(snap.gpuMemUsed))
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } headerTrailing: {
            if snap.gpuCores > 0 {
                Text("\(snap.gpuCores) cores")
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var v2StorageCard: some View {
        Card("STORAGE", "internaldrive", pal, fillHeight: true) {
            HStack(spacing: 6) {
                Text(snap.diskName).font(Palette.body).lineLimit(1)
                Spacer(minLength: 4)
                Text(pct0(snap.diskUsedPct))
                    .font(Palette.body.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Bar(snap.diskUsedPct, pal.accent, pal.track)
            HStack {
                Text("\(bytesGB(snap.diskAvail, giB: false)) free")
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Text(bytesGB(snap.diskTotal, giB: false))
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            NetChart(up: snap.diskWriteHistory, down: snap.diskReadHistory)
                .frame(minHeight: 44, idealHeight: 44, maxHeight: .infinity)
            let extras = Array(snap.volumes.filter { $0.name != snap.diskName }.prefix(2))
            if !extras.isEmpty {
                Divider().padding(.vertical, 1)
                ForEach(extras) { v in
                    HStack(spacing: 6) {
                        Text(v.name).font(Palette.tiny).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(bytesGB(v.avail, giB: false)) free")
                            .font(Palette.tiny.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Bar(v.usedPct, pal.accent, pal.track)
                            .frame(width: 40)
                    }
                }
            }
        } headerTrailing: {
            HStack(spacing: 6) {
                Text("W \(rate(snap.diskWrite))")
                    .foregroundStyle(NetChart.upCol)
                Text("R \(rate(snap.diskRead))")
                    .foregroundStyle(NetChart.downCol)
            }
            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
        }
    }

    // MARK: - Column 2: Memory & Thermals

    private var v2RamCard: some View {
        let total = max(Double(snap.ramTotal), 1)
        let freeBytes = snap.ramTotal > snap.ramUsed ? snap.ramTotal - snap.ramUsed : 0
        return Card("RAM", "memorychip", pal) {
            Sparkline(values: snap.ramHistory, color: pal.accent)
                .frame(height: 30)
            Bar(snap.ramPressure, pal.accent, pal.track)
            HStack(spacing: 10) {
                v2RamMini("Used", bytesGB(snap.ramUsed), Double(snap.ramUsed) / total)
                v2RamMini("Wired", bytesGB(snap.ramWired), Double(snap.ramWired) / total)
            }
            HStack(spacing: 10) {
                v2RamMini("Comp", bytesGB(snap.ramCompressed), Double(snap.ramCompressed) / total)
                v2RamMini("Free", bytesGB(freeBytes), Double(freeBytes) / total)
            }
            if snap.ramSwapTotal > 0 {
                HStack {
                    Text("Swap").font(Palette.tiny).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(bytesGB(snap.ramSwapUsed)) / \(bytesGB(snap.ramSwapTotal))")
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } headerTrailing: {
            Text(pct0(snap.ramPressure))
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func v2RamMini(_ label: String, _ value: String, _ frac: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(label).font(Palette.tiny).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(value).font(Palette.tiny.monospacedDigit())
            }
            Bar(frac, pal.accent, pal.track)
        }
        .frame(maxWidth: .infinity)
    }

    private var v2TopRamCard: some View {
        Card("PROCESSES", "square.grid.2x2", pal, fillHeader: true) {
            let count = max(3, prefs.ramProcCount)
            let visibleSlots = min(count, 10)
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

            let rows = VStack(spacing: 3) {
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
                                Spacer(minLength: 4)
                                Text(bytesGB(p.mem))
                                    .font(Palette.body.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .opacity(app.vanish[p.id] == nil ? 1 : 0)
                            ProcessKillButton(process: p, app: app, pal: pal)
                        }
                        if let start = app.vanish[p.id] {
                            ThanosDust(seed: Int(p.id), start: start)
                        }
                    }
                    .frame(height: 18)
                }
                if procs.count < visibleSlots && q.isEmpty {
                    ForEach(0..<(visibleSlots - procs.count), id: \.self) { _ in
                        HStack(spacing: 5) {
                            Color.clear.frame(width: 14, height: 14)
                            Text("—").font(Palette.body).foregroundStyle(.tertiary)
                            Spacer()
                            Text("—").font(Palette.body.monospacedDigit()).foregroundStyle(.tertiary)
                            Color.clear.frame(width: 18, height: 18)
                        }
                        .frame(height: 18)
                    }
                } else if procs.isEmpty && !q.isEmpty {
                    Text("No matches for “\(q)”")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
            }

            if count > 10 {
                ScrollView { rows }
                    .frame(maxHeight: 210)
            } else {
                rows
            }
        } headerTrailing: {
            ProcSearchField(pal: pal)
        }
    }

    private func tempColor(_ c: Double) -> Color {
        if c >= 90 { return .red }
        if c >= 75 { return .orange }
        return .secondary
    }

    private func v2SensorsCard(fillHeight: Bool) -> some View {
        let sorted = snap.temps.sorted { $0.c > $1.c }
        let shown = Array(sorted.prefix(8))
        let allTooltip = sorted.map { String(format: "%@: %.1f °C", $0.name, $0.c) }.joined(separator: "\n")
        return Card("TEMPERATURES", "thermometer", pal, fillHeight: fillHeight) {
            if shown.isEmpty {
                Text("No thermal sensors reported")
                    .font(Palette.tiny)
                    .foregroundStyle(.secondary)
            } else {
                let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                LazyVGrid(columns: cols, alignment: .leading, spacing: 4) {
                    ForEach(shown) { t in
                        HStack(spacing: 4) {
                            Text(t.name)
                                .font(Palette.tiny)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(String(format: "%.0f°", t.c))
                                .font(Palette.tiny.weight(.semibold).monospacedDigit())
                                .foregroundStyle(tempColor(t.c))
                        }
                    }
                }
                .help(allTooltip)
            }
        } headerTrailing: {
            if let hot = sorted.first {
                HStack(spacing: 4) {
                    if sorted.count > 8 {
                        Text("+\(sorted.count - 8)")
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary.opacity(0.75))
                    }
                    Text(String(format: "%.0f °C", hot.c))
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(tempColor(hot.c))
                }
            }
        }
    }

    private var v2FansCard: some View {
        Card("FANS", "fan", pal, fillHeight: true) {
            if let err = app.fanCtlError {
                Text(err)
                    .font(Palette.tiny)
                    .foregroundStyle(.red)
                    .lineLimit(2)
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
                .frame(minHeight: 88, idealHeight: 88, maxHeight: .infinity)
            } else {
                Sparkline(values: snap.fanHistory, color: pal.accent)
                    .frame(minHeight: 22, idealHeight: 22, maxHeight: .infinity)
                    .padding(.bottom, 1)
                ForEach(snap.fans) { f in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(f.name).font(Palette.body)
                            Spacer()
                            Text("\(Int(f.rpm.rounded())) RPM")
                                .font(Palette.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if app.fanMode == .manual {
                            FanSlider(
                                min: f.minRPM > 500 ? f.minRPM : fanLo,
                                max: f.maxRPM > fanLo ? f.maxRPM : fanHi,
                                value: app.fanTargets[f.id] ?? f.rpm
                            ) { app.setFanTarget(f.id, $0) }
                            .frame(height: 16)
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
    }

    // MARK: - Column 3: Network, VPN & Power

    private var v2NetCard: some View {
        Card("NETWORK", "network", pal, fillHeight: true) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(rate(snap.netOut))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    Text("Upload").font(Palette.tiny).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(rate(snap.netIn))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    Text("Download").font(Palette.tiny).foregroundStyle(.secondary)
                }
            }
            NetChart(up: snap.netOutHistory, down: snap.netInHistory)
                .frame(minHeight: 44, idealHeight: 44, maxHeight: .infinity)
            if snap.netTopName != "—" {
                Divider().padding(.vertical, 1)
                HStack(spacing: 5) {
                    icon(snap.netTopIcon)
                    Text(snap.netTopName).font(Palette.tiny).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(rate(snap.netTopBps))
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        } headerTrailing: {
            HStack(spacing: 6) {
                Text("↑ \(rate(snap.netOutPeak))").foregroundStyle(NetChart.upCol)
                Text("↓ \(rate(snap.netInPeak))").foregroundStyle(NetChart.downCol)
            }
            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
        }
    }

    private var v2ConnectivityCard: some View {
        Card("CONNECTION", "globe", pal) {
            if snap.wifi {
                if snap.netSSID != "—" {
                    GeoInfoRow(icon: "wifi", title: "Wi-Fi", value: snap.netSSID)
                }
                let linkParts: [String] = [
                    snap.netRSSI != 0 ? "\(snap.netRSSI) dBm" : nil,
                    snap.netTxRate > 0 ? "\(Int(round(snap.netTxRate))) Mbps" : nil
                ].compactMap { $0 }
                if !linkParts.isEmpty {
                    GeoInfoRow(icon: "waveform", title: "Link", value: linkParts.joined(separator: " · "))
                }
                Divider().padding(.vertical, 1)
            }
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
                    let angle: Double = app.fetchingIP
                        ? (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.8) / 0.8) * 360.0
                        : 0.0
                    Image(systemName: app.fetchingIP ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(app.fetchingIP ? pal.accent : .secondary)
                        .rotationEffect(.degrees(angle))
                }
            }
            .buttonStyle(.plain)
            .help("Refresh Public IP & Geolocation")
        }
    }

    private var v2BatteryCard: some View {
        Card("BATTERY", "battery.100percent", pal) {
            HStack(spacing: 6) {
                Text(pct0(snap.battCharge))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                Bar(snap.battCharge, chargeColor(snap.battCharge), pal.track, charging: snap.charging)
                Text(snap.charging ? "Charging" : "Battery")
                    .font(Palette.tiny)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            HStack(spacing: 8) {
                v2InlineStat(snap.charging ? "Full" : "Left", batteryTimeRemainingText)
                Spacer(minLength: 2)
                v2InlineStat("Health", pct0(snap.battHealth))
                v2InlineStat("Cycles", "\(snap.battCycles)")
            }
            if snap.systemLoadW > 0 || snap.adapterPowerW > 0 {
                let splitting = snap.charging && snap.batteryPowerW > 0
                PowerSankeyView(
                    adapterW: snap.adapterPowerW,
                    batteryW: snap.batteryPowerW,
                    systemW: snap.systemLoadW,
                    charging: snap.charging,
                    accent: pal.accent
                )
                .frame(height: splitting ? 72 : 34)
                .padding(.top, 2)
            }
            let topEnergy = Array(snap.energyProcesses.prefix(3))
            if !topEnergy.isEmpty {
                Divider().padding(.vertical, 1)
                ForEach(topEnergy) { p in
                    HStack(spacing: 5) {
                        icon(p.icon)
                        Text(p.name).font(Palette.tiny).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(watts(p.energyW))
                            .font(Palette.tiny.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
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
    }

    // MARK: - Bottom Toolbar

    private var v2Toolbar: some View {
        let ordered = prefs.toolbarOrder.filter { prefs.toolbar.contains($0) }
        return HStack(spacing: 3) {
            ForEach(ordered, id: \.self) { id in
                if id == "interval" {
                    toolbarItem(for: id)
                        .frame(minWidth: 32)
                } else {
                    toolbarItem(for: id)
                }
            }
            tool("rectangle.split.2x1", "Switch to Classic (v1) layout") {
                prefs.setDropLayout("v1")
            }
            tool("gearshape.fill", "Settings") {
                app.openSettings()
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(pal.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func v2InlineStat(_ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(Palette.tiny)
                .foregroundStyle(.secondary.opacity(0.8))
            Text(value)
                .font(Palette.tiny.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct V2CoreCell: View {
    let core: CoreSample
    let size: CGFloat
    let accent: Color
    let track: Color

    private var shortName: String {
        if core.name.hasPrefix("Performance Core #") {
            return "P" + core.name.replacingOccurrences(of: "Performance Core #", with: "")
        } else if core.name.hasPrefix("Efficiency Core #") {
            return "E" + core.name.replacingOccurrences(of: "Efficiency Core #", with: "")
        } else if core.name.hasPrefix("Core #") {
            return core.name.replacingOccurrences(of: "Core #", with: "")
        }
        return "\(core.id + 1)"
    }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .stroke(track, lineWidth: 2.4)
                Circle()
                    .trim(from: 0, to: CGFloat(min(1, max(0.001, core.usage))))
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(round(core.usage * 100)))")
                    .font(.system(size: size <= 22 ? 7.5 : 8.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .frame(width: size, height: size)
            Text(shortName)
                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .help("\(core.name): \(Int(round(core.usage * 100)))%")
    }
}

private struct V2VpnSlot: View {
    let app: App
    let pal: Palette
    @ObservedObject var vpn = VpnManager.shared

    var body: some View {
        if vpn.enabled {
            VpnDetailCard(vpn: vpn, pal: pal, maxInlineNodes: 4, maxNodeHeight: 108)
        } else {
            Card("VPN", "lock.shield", pal) {
                EmptyView()
            } headerTrailing: {
                Text("Configure")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(pal.track.opacity(0.85), in: Capsule())
                    .overlay {
                        HoverPad(tip: "Open VPN settings", captureHits: true, onClick: {
                            app.openSettings(page: "vpn")
                        }, radius: 10)
                    }
            }
        }
    }
}
