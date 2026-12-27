import SwiftUI

// MARK: - Non-Guillotine 11-Tile Bento Grid Layout Engine

private struct BentoSlot: Equatable {
    let col: Int
    let row: Int
    let colSpan: Int
    let rowSpan: Int
}

private struct BentoSlotKey: LayoutValueKey {
    static let defaultValue = BentoSlot(col: 0, row: 0, colSpan: 1, rowSpan: 1)
}

private struct BentoMosaicSpec {
    let cols: Int = 24
    let rows: Int = 25
    let rowUnit: CGFloat = 24.5
    let gap: CGFloat = 6

    let cpu: BentoSlot
    let gpu: BentoSlot
    let system: BentoSlot
    let network: BentoSlot
    let vpnConn: BentoSlot
    let ramProcs: BentoSlot
    let topCpu: BentoSlot
    let memory: BentoSlot
    let battery: BentoSlot
    let thermals: BentoSlot
    let storage: BentoSlot

    var totalHeight: CGFloat {
        CGFloat(rows) * rowUnit - gap
    }

    func tileHeight(_ slot: BentoSlot) -> CGFloat {
        CGFloat(slot.rowSpan) * rowUnit - gap
    }

    /// 11-tile interlocking pinwheel mosaic (0 full H-cuts, 0 full V-cuts, 0 '+' crossings,
    /// every T-junction staggered >= 48 pt, 100% airtight fill, zero popover height jump on
    /// charging split or fan curve toggle). Dynamically trades vertical space between Network
    /// and VPN/Connection when VPN is disabled.
    static func resolve(vpnEnabled: Bool) -> BentoMosaicSpec {
        let netRows = vpnEnabled ? 5 : 7
        let vpnStart = 4 + netRows // 9 when VPN on, 11 when VPN off
        let vpnRows = 19 - vpnStart // 10 when VPN on, 8 when VPN off

        return BentoMosaicSpec(
            cpu:      BentoSlot(col:  0, row:  0, colSpan: 10, rowSpan:  6),
            gpu:      BentoSlot(col: 10, row:  0, colSpan:  6, rowSpan:  6),
            system:   BentoSlot(col: 16, row:  0, colSpan:  8, rowSpan:  4),
            network:  BentoSlot(col: 16, row:  4, colSpan:  8, rowSpan: netRows),
            vpnConn:  BentoSlot(col: 16, row: vpnStart, colSpan: 8, rowSpan: vpnRows),
            ramProcs: BentoSlot(col:  0, row:  6, colSpan:  8, rowSpan: 11),
            topCpu:   BentoSlot(col:  8, row:  6, colSpan:  8, rowSpan:  8),
            memory:   BentoSlot(col:  8, row: 14, colSpan:  8, rowSpan:  5),
            battery:  BentoSlot(col:  0, row: 17, colSpan:  8, rowSpan:  8),
            thermals: BentoSlot(col:  8, row: 19, colSpan: 10, rowSpan:  6),
            storage:  BentoSlot(col: 18, row: 19, colSpan:  6, rowSpan:  6)
        )
    }
}

private struct BentoGridLayout: Layout {
    let cols: Int
    let rows: Int
    let rowUnit: CGFloat
    let gap: CGFloat

    private func snapPx(_ v: CGFloat) -> CGFloat {
        (v * 2).rounded() / 2
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? Dashboard.v2InnerWidth
        let h = snapPx(CGFloat(rows) * rowUnit - gap)
        return CGSize(width: w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let colUnit = (bounds.width + gap) / CGFloat(cols)
        let rUnit = (bounds.height + gap) / CGFloat(rows)
        for view in subviews {
            let s = view[BentoSlotKey.self]
            let x0 = snapPx(bounds.minX + CGFloat(s.col) * colUnit)
            let x1 = snapPx(bounds.minX + CGFloat(s.col + s.colSpan) * colUnit) - gap
            let y0 = snapPx(bounds.minY + CGFloat(s.row) * rUnit)
            let y1 = snapPx(bounds.minY + CGFloat(s.row + s.rowSpan) * rUnit) - gap
            let w = max(0, x1 - x0)
            let h = max(0, y1 - y0)
            view.place(
                at: CGPoint(x: x0, y: y0),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: w, height: h)
            )
        }
    }
}

// MARK: - V2 Bento Dashboard

extension Dashboard {
    static let v2Width: CGFloat = 780
    static let v2InnerWidth: CGFloat = 768

    var v2Pane: some View {
        V2BentoRoot(dashboard: self, app: app, prefs: prefs, updater: updater)
    }

    // MARK: - Tile 1: Wide Hero CPU (316 x 141)

    var v2BentoCpuCard: some View {
        let total = min(1, max(0, snap.cpuUser + snap.cpuSystem))
        let idle = max(0, 1 - total)
        return Card("CPU", "cpu", pal, fillHeight: true) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(Int(round(total * 100)))%")
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                HStack(spacing: 7) {
                    HStack(spacing: 3) {
                        Circle().fill(pal.accent).frame(width: 5, height: 5)
                        Text("User \(Int(round(snap.cpuUser * 100)))%")
                    }
                    HStack(spacing: 3) {
                        Circle().fill(pal.accent.opacity(0.45)).frame(width: 5, height: 5)
                        Text("Sys \(Int(round(snap.cpuSystem * 100)))%")
                    }
                }
                .font(Palette.tiny.monospacedDigit())
                .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("Idle \(Int(round(idle * 100)))%")
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary.opacity(0.78))
            }
            Sparkline(values: snap.cpuHistory, color: pal.accent)
                .frame(height: 24)
            CPULoadBar(
                user: max(0, snap.cpuUser),
                system: max(0, snap.cpuSystem),
                accent: NSColor(pal.accent),
                track: NSColor(pal.track)
            )
            .frame(height: 4.5)
            Spacer(minLength: 2)
            if !snap.cores.isEmpty {
                V2CoreBarsStrip(cores: snap.cores, accent: pal.accent, track: pal.track)
            }
        } headerTrailing: {
            HStack(spacing: 6) {
                Text("MIN \(Int(round(snap.cpuMin * 100)))%")
                Text("AVG \(Int(round(snap.cpuAvg * 100)))%")
                Text("MAX \(Int(round(snap.cpuMax * 100)))%")
            }
            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Tile 2: Compact Square GPU Chip (188 x 141)

    var v2BentoGpuCard: some View {
        let memTotal = snap.gpuMemAlloc > 0 ? snap.gpuMemAlloc : snap.gpuMemTotal
        let tilerCol = Color(red: 0.56, green: 0.44, blue: 0.96)
        return Card("GPU", "display", pal, fillHeight: true) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(Int(round(snap.gpuUsage * 100)))%")
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                Spacer(minLength: 2)
                Text(snap.gpuName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Bar(snap.gpuUsage, pal.accent, pal.track)
            Spacer(minLength: 2)
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Text("Render")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .leading)
                    Bar(snap.gpuRenderer, pal.accent, pal.track)
                    Text("\(Int(round(snap.gpuRenderer * 100)))%")
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                }
                HStack(spacing: 5) {
                    Text("Tiler")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .leading)
                    Bar(snap.gpuTiler, tilerCol, pal.track)
                    Text("\(Int(round(snap.gpuTiler * 100)))%")
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .trailing)
                }
            }
            Spacer(minLength: 2)
            if snap.gpuMemUsed > 0 || memTotal > 0 {
                HStack {
                    Text("VRAM")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(memTotal > 0 ? "\(v2CompactGB(snap.gpuMemUsed)) / \(v2CompactGB(memTotal))" : v2CompactGB(snap.gpuMemUsed))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineLimit(1)
                }
            }
        } headerTrailing: {
            if snap.gpuCores > 0 {
                Text("\(snap.gpuCores) cores")
                    .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Tile 3: Top-Right System Hub (252 x 92)

    private func v2FormatUptime(_ sec: TimeInterval) -> String {
        let total = max(0, Int(sec))
        let d = total / 86400
        let h = (total % 86400) / 3600
        let m = (total % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    private var v2AwakeBadgeText: String? {
        guard app.isAwakeActive else { return nil }
        if let rem = app.awakeRemainingSeconds {
            let h = rem / 3600
            let m = (rem % 3600) / 60
            let s = rem % 60
            if h > 0 { return String(format: "%dh %02dm", h, m) }
            if m > 0 { return "\(m)m" }
            return "\(s)s"
        }
        return "∞"
    }

    @ViewBuilder
    private func v2HubButton(_ id: String) -> some View {
        switch id {
        case "_v1":
            tool("rectangle.split.2x1", "Switch to Classic (v1) layout") {
                prefs.setDropLayout("v1")
            }
        case "_settings":
            tool("gearshape.fill", "Settings") {
                app.openSettings()
            }
        default:
            toolbarItem(for: id)
        }
    }

    var v2BentoSystemCard: some View {
        let launchers = prefs.toolbarOrder.filter {
            prefs.toolbar.contains($0) && ["activity", "terminal", "app1", "app2", "app3"].contains($0)
        }
        let controls = prefs.toolbarOrder.filter {
            prefs.toolbar.contains($0) && ["interval", "theme", "awake"].contains($0)
        }
        let allItems = launchers + controls + ["_v1", "_settings"]
        let splitAt = (allItems.count + 1) / 2
        let topRow = Array(allItems.prefix(splitAt))
        let bottomRow = Array(allItems.dropFirst(splitAt))
        let uptimeVal = snap.uptimeSec > 0 ? snap.uptimeSec : ProcessInfo.processInfo.systemUptime
        let shortChip = snap.gpuName.replacingOccurrences(of: "Apple ", with: "")

        return Card("SYSTEM", "macbook", pal, fillHeight: true) {
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        Image(systemName: "clock")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary.opacity(0.8))
                        Text("up \(v2FormatUptime(uptimeVal))")
                    }
                    Spacer(minLength: 4)
                    Text(String(format: "load %.2f", snap.loadAvg1))
                }
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(topRow, id: \.self) { id in
                            v2HubButton(id)
                        }
                    }
                    if !bottomRow.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(bottomRow, id: \.self) { id in
                                v2HubButton(id)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        } headerTrailing: {
            if let badge = v2AwakeBadgeText {
                HStack(spacing: 3) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 8, weight: .semibold))
                    Text(badge)
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded).monospacedDigit())
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(pal.accent.opacity(0.32), in: Capsule())
                .overlay(Capsule().stroke(pal.accent.opacity(0.55), lineWidth: 0.75))
            } else if !shortChip.isEmpty && shortChip != "GPU" {
                Text(shortChip)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Tile 4: Dynamic Network Card (252 x 116..165)

    var v2BentoNetworkCard: some View {
        let linkLabel: String = {
            if snap.wifi && snap.netTxRate > 0 {
                return "\(Int(round(snap.netTxRate))) Mbps"
            }
            return snap.netInterface
        }()
        return Card("NETWORK", "network", pal, fillHeight: true) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 3) {
                    Text("↑")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(NetChart.upCol)
                    Text(rate(snap.netOut))
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text("↓")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(NetChart.downCol)
                    Text(rate(snap.netIn))
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                }
            }
            NetChart(up: snap.netOutHistory, down: snap.netInHistory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 4) {
                if snap.netTopName != "—" {
                    if let ic = snap.netTopIcon {
                        icon(ic)
                    } else {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    Text(snap.netTopName)
                        .font(Palette.tiny.weight(.medium))
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineLimit(1)
                    Text(rate(snap.netTopBps))
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Image(systemName: snap.wifi ? "wifi" : "cable.connector")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Text(snap.netName)
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(linkLabel)
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } headerTrailing: {
            HStack(spacing: 5) {
                Text("↑ \(rate(snap.netOutPeak))").foregroundStyle(NetChart.upCol)
                Text("↓ \(rate(snap.netInPeak))").foregroundStyle(NetChart.downCol)
            }
            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
        }
    }

    // MARK: - Tile 5: Tall Left RAM Processes (252 x 264)

    func v2BentoRamProcsCard(tileHeight: CGFloat) -> some View {
        let rowH: CGFloat = 19
        let rowSpacing: CGFloat = 3
        let availableListH = max(60, tileHeight - 38)
        let visibleRows = max(3, Int(floor((availableListH + rowSpacing) / (rowH + rowSpacing))))
        let exactListH = CGFloat(visibleRows) * rowH + CGFloat(visibleRows - 1) * rowSpacing

        let ramLimit = max(visibleRows, prefs.ramProcCount)
        let q = app.procQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let ramPool: [ProcSample] = {
            var list = snap.memProcesses.filter { !app.killedIds.contains($0.id) }
            let liveIds = Set(list.map(\.id))
            for g in app.vanishGhosts.values where !liveIds.contains(g.id) {
                list.append(g)
            }
            list.sort { $0.mem > $1.mem }
            return list
        }()
        let ramFiltered = q.isEmpty ? ramPool : ramPool.filter { $0.name.localizedCaseInsensitiveContains(q) }
        let ramProcs = Array(ramFiltered.prefix(ramLimit))

        let ramList = VStack(spacing: rowSpacing) {
            ForEach(ramProcs) { p in
                ZStack {
                    HStack(spacing: 5) {
                        HStack(spacing: 5) {
                            icon(p.icon)
                            HStack(spacing: 3.5) {
                                Text(p.name)
                                    .font(.system(size: 11.5))
                                    .lineLimit(1)
                                if p.count > 1 {
                                    Text("\(p.count)")
                                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 0.5)
                                        .background(pal.track, in: Capsule())
                                }
                            }
                            Spacer(minLength: 4)
                            Text(bytesGB(p.mem))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .opacity(app.vanish[p.id] == nil ? 1 : 0)
                        ProcessKillButton(process: p, app: app, pal: pal)
                    }
                    if let start = app.vanish[p.id] {
                        ThanosDust(seed: Int(p.id), start: start)
                    }
                }
                .frame(height: rowH)
            }
            if ramProcs.isEmpty {
                Text(q.isEmpty ? "No processes" : "No matches for “\(q)”")
                    .font(Palette.tiny)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
        }

        return Card("PROCESSES", "square.grid.2x2", pal, fillHeader: true, fillHeight: true) {
            if ramProcs.count > visibleRows {
                ScrollView(.vertical, showsIndicators: false) { ramList }
                    .frame(height: exactListH)
            } else {
                ramList
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        } headerTrailing: {
            ProcSearchField(pal: pal)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Tile 6: Central Core Top CPU (252 x 190)

    func v2BentoTopCpuCard(tileHeight: CGFloat) -> some View {
        let rowH: CGFloat = 19
        let rowSpacing: CGFloat = 3
        let availableListH = max(60, tileHeight - 36)
        let maxRows = max(3, Int(floor((availableListH + rowSpacing) / (rowH + rowSpacing))))

        let cores = Double(max(1, app.sampler.totalCores))
        let procSum = snap.processes.reduce(0.0) { $0 + $1.cpu } / cores
        let otherCpu = max(0, (snap.cpuUser + snap.cpuSystem) - procSum)
        let showOtherCpu = otherCpu >= 0.08
        let cpuSlots = showOtherCpu ? max(1, maxRows - 1) : maxRows
        let cpuLimit = max(3, prefs.cpuProcCount)
        let cpuProcs = Array(snap.processes.prefix(min(cpuLimit, cpuSlots)))

        return Card("TOP CPU", "gauge.with.dots.needle.67percent", pal, fillHeight: true) {
            VStack(spacing: rowSpacing) {
                ForEach(cpuProcs) { p in
                    HStack(spacing: 5) {
                        icon(p.icon)
                        HStack(spacing: 3.5) {
                            Text(p.name)
                                .font(.system(size: 11.5))
                                .lineLimit(1)
                            if p.count > 1 {
                                Text("\(p.count)")
                                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 3.5)
                                    .padding(.vertical, 0.5)
                                    .background(pal.track, in: Capsule())
                            }
                        }
                        Spacer(minLength: 4)
                        let cpuVal = prefs.cpuProcMode == "perCore" ? p.cpu : (p.cpu / cores)
                        Text(pct1(cpuVal))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: rowH)
                }
                if cpuProcs.isEmpty {
                    Text("Idle")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
                Spacer(minLength: 0)
                if showOtherCpu {
                    Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 14)
                        Text("Kernel / Other")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(pct1(prefs.cpuProcMode == "perCore" ? otherCpu * cores : otherCpu))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: rowH)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        } headerTrailing: {
            let isPerCore = prefs.cpuProcMode == "perCore"
            HStack(spacing: 2) {
                v2ModePill("Total", active: !isPerCore) {
                    prefs.setCpuProcMode("total")
                }
                v2ModePill("Core", active: isPerCore) {
                    prefs.setCpuProcMode("perCore")
                }
            }
        }
    }

    private func v2ModePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Text(title)
            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
            .foregroundStyle(active ? .primary : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(active ? pal.accent.opacity(0.32) : pal.track.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(active ? pal.accent.opacity(0.55) : Color.clear, lineWidth: 0.75))
            .overlay {
                HoverPad(captureHits: true, onClick: action, radius: 10)
            }
    }

    // MARK: - Tile 7: Center-Lower Memory Card (252 x 116)

    var v2BentoMemoryCard: some View {
        let total = max(Double(snap.ramTotal), 1)
        let wiredBytes = snap.ramWired
        let compBytes = snap.ramCompressed
        let appBytes = snap.ramUsed > (wiredBytes + compBytes) ? (snap.ramUsed - wiredBytes - compBytes) : 0
        let freeBytes = snap.ramTotal > snap.ramUsed ? (snap.ramTotal - snap.ramUsed) : 0

        let wiredF = min(1, Double(wiredBytes) / total)
        let appF = min(1, Double(appBytes) / total)
        let compF = min(1, Double(compBytes) / total)
        let appColor = pal.accent.opacity(0.52)
        let compColor = Color(red: 0.96, green: 0.62, blue: 0.16)

        return Card("MEMORY", "memorychip", pal, fillHeight: true) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Int(round(snap.ramPressure * 100)))%")
                    .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                Spacer(minLength: 4)
                if snap.ramSwapTotal > 0 {
                    Text("Swap \(v2CompactGB(snap.ramSwapUsed)) / \(v2CompactGB(snap.ramSwapTotal))")
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Sparkline(values: snap.ramHistory, color: pal.accent)
                .frame(height: 18)
            V2SegmentedBar(
                segments: [
                    (wiredF, pal.accent),
                    (appF, appColor),
                    (compF, compColor)
                ],
                track: pal.track
            )
            .frame(height: 5)
            Spacer(minLength: 1)
            HStack(spacing: 0) {
                v2RamDotStat(pal.accent, "Wired", v2CompactGB(wiredBytes))
                Spacer(minLength: 2)
                v2RamDotStat(appColor, "App", v2CompactGB(appBytes))
                Spacer(minLength: 2)
                v2RamDotStat(compColor, "Comp", v2CompactGB(compBytes))
                Spacer(minLength: 2)
                v2RamDotStat(pal.track, "Free", v2CompactGB(freeBytes))
            }
        } headerTrailing: {
            Text("\(v2ShortGB(snap.ramUsed)) / \(v2ShortGB(snap.ramTotal))")
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func v2RamDotStat(_ color: Color, _ label: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 4.5, height: 4.5)
                Text(label)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
            }
            Text(val)
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(1)
        }
    }

    // MARK: - Tile 8: Bottom-Left Battery & Power Flow (252 x 190)

    var v2BentoBatteryCard: some View {
        let splitting = snap.charging && snap.batteryPowerW > 0
        let topEnergy = Array(snap.energyProcesses.prefix(2))
        return Card("BATTERY", "battery.100percent", pal, fillHeight: true) {
            HStack(spacing: 6) {
                Text("\(Int(round(snap.battCharge * 100)))%")
                    .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                Bar(snap.battCharge, chargeColor(snap.battCharge), pal.track, charging: snap.charging)
                Text(batteryTimeRemainingText)
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(spacing: 6) {
                Text(snap.charging ? "Charging" : "On Battery")
                    .font(Palette.tiny)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("Health \(Int(round(snap.battHealth * 100)))% · \(snap.battCycles) cyc")
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if snap.systemLoadW > 0 || snap.adapterPowerW > 0 {
                Spacer(minLength: 0)
                PowerSankeyView(
                    adapterW: snap.adapterPowerW,
                    batteryW: snap.batteryPowerW,
                    systemW: snap.systemLoadW,
                    charging: snap.charging,
                    accent: pal.accent
                )
                .frame(height: splitting ? 64 : 38)
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
            }
            if !topEnergy.isEmpty {
                Divider().padding(.vertical, 1)
                HStack(spacing: 6) {
                    ForEach(topEnergy) { p in
                        HStack(spacing: 4) {
                            icon(p.icon)
                            Text(p.name)
                                .font(Palette.tiny)
                                .lineLimit(1)
                            Text(watts(p.energyW))
                                .font(Palette.tiny.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                        if p.id != topEnergy.last?.id {
                            Spacer(minLength: 4)
                        }
                    }
                    if topEnergy.count == 1 {
                        Spacer(minLength: 0)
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
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(on ? pal.accent.opacity(0.32) : pal.track.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(on ? pal.accent.opacity(0.55) : Color.clear, lineWidth: 0.75))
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

    // MARK: - Tile 9: Bottom-Center Wide Thermals & Fans (316 x 141)

    private func v2TempColor(_ c: Double) -> Color {
        if c >= 90 { return .red }
        if c >= 75 { return .orange }
        return .secondary
    }

    var v2BentoThermalsCard: some View {
        let sortedAll = snap.temps.sorted { $0.c > $1.c }
        var seenNames = Set<String>()
        let uniqueTemps = sortedAll.filter { seenNames.insert($0.name).inserted }
        let hasFans = !snap.fans.isEmpty
        let tempCap = hasFans ? 6 : 9
        let shownTemps = Array(uniqueTemps.prefix(tempCap))
        let allTooltip = sortedAll.map { String(format: "%@: %.1f °C", $0.name, $0.c) }.joined(separator: "\n")

        return Card("THERMALS & FANS", "thermometer", pal, fillHeight: true) {
            if let err = app.fanCtlError {
                Text(err)
                    .font(Palette.tiny)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            if app.fanMode == .curve && hasFans {
                HStack {
                    Text(String(format: "Hottest %.0f °C → %.0f RPM", app.hottestTemp(), app.curveTarget()))
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                FanCurveEditor(
                    points: prefs.fanCurve,
                    rpmLo: fanLo,
                    rpmHi: fanHi,
                    nowTemp: app.hottestTemp(),
                    nowRPM: app.curveTarget(),
                    dark: app.currentScheme == .dark,
                    onChange: { i, t, r in prefs.setCurvePoint(i, temp: t, rpm: r) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if shownTemps.isEmpty {
                    Text("No thermal sensors reported")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                } else {
                    let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 5) {
                        ForEach(shownTemps) { t in
                            HStack(spacing: 4) {
                                Text(t.name)
                                    .font(Palette.tiny)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(String(format: "%.0f°", t.c))
                                    .font(Palette.tiny.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(v2TempColor(t.c))
                            }
                        }
                    }
                    .help(allTooltip)
                }

                Spacer(minLength: 0)

                if hasFans {
                    Divider().padding(.vertical, 1)
                    VStack(spacing: app.fanMode == .manual ? 4 : 5) {
                        ForEach(snap.fans) { f in
                            if app.fanMode == .manual {
                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack {
                                        Text(f.name).font(Palette.tiny)
                                        Spacer()
                                        Text("\(Int(f.rpm.rounded())) RPM")
                                            .font(Palette.tiny.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    FanSlider(
                                        min: f.minRPM > 500 ? f.minRPM : fanLo,
                                        max: f.maxRPM > fanLo ? f.maxRPM : fanHi,
                                        value: app.fanTargets[f.id] ?? f.rpm
                                    ) { app.setFanTarget(f.id, $0) }
                                    .frame(height: 14)
                                }
                            } else {
                                let spinning = f.rpm >= 10
                                HStack(spacing: 6) {
                                    Image(systemName: "fan")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(spinning ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.65))
                                    Text(f.name)
                                        .font(Palette.tiny)
                                        .foregroundStyle(spinning ? Color.primary : Color.secondary)
                                    Spacer(minLength: 2)
                                    Text("\(Int(f.rpm.rounded())) RPM")
                                        .font(Palette.tiny.weight(spinning ? .medium : .regular).monospacedDigit())
                                        .foregroundStyle(spinning ? Color.primary.opacity(0.9) : Color.secondary.opacity(0.65))
                                        .frame(minWidth: 56, alignment: .trailing)
                                    Bar(f.maxRPM > 0 ? min(1, f.rpm / f.maxRPM) : 0, pal.accent, pal.track)
                                        .frame(width: 72)
                                }
                            }
                        }
                    }
                }
            }
        } headerTrailing: {
            HStack(spacing: 3) {
                if let hot = sortedAll.first {
                    Text(String(format: "%.0f°", hot.c))
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(v2TempColor(hot.c))
                        .padding(.trailing, hasFans ? 3 : 0)
                }
                if hasFans {
                    fanModeChip("Auto", .auto)
                    fanModeChip("Manual", .manual)
                    fanModeChip("Curve", .curve)
                }
            }
        }
    }

    // MARK: - Tile 10: Bottom-Right Square Storage Chip (188 x 141 — diagonal twin of GPU)

    var v2BentoStorageCard: some View {
        Card("STORAGE", "internaldrive", pal, fillHeight: true) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(Int(round(snap.diskUsedPct * 100)))%")
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                Spacer(minLength: 2)
                Text(snap.diskName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Bar(snap.diskUsedPct, pal.accent, pal.track)
            HStack {
                Text("\(v2ShortGB(snap.diskAvail, giB: false)) free")
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(v2ShortGB(snap.diskTotal, giB: false))
                    .font(Palette.tiny.monospacedDigit())
                    .foregroundStyle(.secondary.opacity(0.75))
                    .lineLimit(1)
            }
            NetChart(up: snap.diskWriteHistory, down: snap.diskReadHistory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 6) {
                Text("W \(rate(snap.diskWrite))").foregroundStyle(NetChart.upCol)
                Spacer(minLength: 2)
                Text("R \(rate(snap.diskRead))").foregroundStyle(NetChart.downCol)
            }
            .font(.system(size: 9, weight: .semibold).monospacedDigit())
        }
    }

    func v2ShortGB(_ b: UInt64, giB: Bool = true) -> String {
        let gb = Double(b) / (giB ? 1_073_741_824.0 : 1_000_000_000.0)
        if gb >= 100 { return String(format: "%.0f GB", gb) }
        if gb >= 10 { return String(format: "%.1f GB", gb) }
        return String(format: "%.2f GB", gb)
    }

    func v2CompactGB(_ b: UInt64, giB: Bool = true) -> String {
        let gb = Double(b) / (giB ? 1_073_741_824.0 : 1_000_000_000.0)
        if gb >= 100 { return String(format: "%.0fG", gb) }
        return String(format: "%.1fG", gb)
    }
}

// MARK: - Reactive Bento Root (zero top bar — 100% pure bento from edge to edge)

private struct V2BentoRoot: View {
    let dashboard: Dashboard
    @ObservedObject var app: App
    @ObservedObject var prefs: Prefs
    @ObservedObject var updater: Updater
    @ObservedObject var vpn = VpnManager.shared

    var body: some View {
        let spec = BentoMosaicSpec.resolve(vpnEnabled: vpn.enabled)
        VStack(spacing: 6) {
            if prefs.updateBanner, let ver = updater.availableVersion {
                dashboard.updateBanner(ver)
            }
            BentoGridLayout(cols: spec.cols, rows: spec.rows, rowUnit: spec.rowUnit, gap: spec.gap) {
                dashboard.v2BentoCpuCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.cpu)
                dashboard.v2BentoGpuCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.gpu)
                dashboard.v2BentoSystemCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.system)
                dashboard.v2BentoNetworkCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.network)
                V2VpnConnectionCard(app: app, pal: dashboard.pal)
                    .layoutValue(key: BentoSlotKey.self, value: spec.vpnConn)
                dashboard.v2BentoRamProcsCard(tileHeight: spec.tileHeight(spec.ramProcs))
                    .layoutValue(key: BentoSlotKey.self, value: spec.ramProcs)
                dashboard.v2BentoTopCpuCard(tileHeight: spec.tileHeight(spec.topCpu))
                    .layoutValue(key: BentoSlotKey.self, value: spec.topCpu)
                dashboard.v2BentoMemoryCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.memory)
                dashboard.v2BentoBatteryCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.battery)
                dashboard.v2BentoThermalsCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.thermals)
                dashboard.v2BentoStorageCard
                    .layoutValue(key: BentoSlotKey.self, value: spec.storage)
            }
            .frame(width: Dashboard.v2InnerWidth, height: spec.totalHeight)
        }
        .frame(width: Dashboard.v2InnerWidth)
    }
}

// MARK: - Compact Micro-Bar Core Visualizer

private struct V2CoreBarsStrip: View {
    let cores: [CoreSample]
    let accent: Color
    let track: Color

    private var pCores: [CoreSample] { cores.filter { $0.name.contains("Performance") } }
    private var eCores: [CoreSample] { cores.filter { $0.name.contains("Efficiency") } }

    private func shortLabel(_ core: CoreSample) -> String {
        if core.name.hasPrefix("Performance Core #") {
            return "P" + core.name.replacingOccurrences(of: "Performance Core #", with: "")
        } else if core.name.hasPrefix("Efficiency Core #") {
            return "E" + core.name.replacingOccurrences(of: "Efficiency Core #", with: "")
        } else if core.name.hasPrefix("Core #") {
            return core.name.replacingOccurrences(of: "Core #", with: "")
        }
        return "\(core.id + 1)"
    }

    private func barCell(_ core: CoreSample, color: Color) -> some View {
        let frac = CGFloat(min(1, max(0.05, core.usage)))
        return VStack(spacing: 2) {
            GeometryReader { g in
                let h = max(2, g.size.height * frac)
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(track)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(color)
                        .frame(height: h)
                }
            }
            .frame(height: 18)
            Text(shortLabel(core))
                .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary.opacity(0.85))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .help("\(core.name): \(Int(round(core.usage * 100)))%")
    }

    var body: some View {
        let effColor = Color(red: 0.20, green: 0.78, blue: 0.45)
        if !pCores.isEmpty || !eCores.isEmpty {
            HStack(spacing: 3.5) {
                ForEach(pCores) { c in
                    barCell(c, color: accent)
                }
                if !pCores.isEmpty && !eCores.isEmpty {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 1, height: 18)
                        .padding(.bottom, 10)
                        .padding(.horizontal, 1.5)
                }
                ForEach(eCores) { c in
                    barCell(c, color: effColor)
                }
            }
        } else {
            HStack(spacing: 3.5) {
                ForEach(cores) { c in
                    barCell(c, color: accent)
                }
            }
        }
    }
}

// MARK: - Segmented Memory Bar

private struct V2SegmentedBar: View {
    let segments: [(Double, Color)]
    let track: Color

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                HStack(spacing: 1) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        let sw = max(0, w * CGFloat(min(1, max(0, seg.0))))
                        if sw > 0.5 {
                            Rectangle()
                                .fill(seg.1)
                                .frame(width: sw)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .clipShape(Capsule())
            }
        }
    }
}

// MARK: - Unified VPN & Connection Control Card

private struct V2VpnConnectionCard: View {
    @ObservedObject var app: App
    let pal: Palette
    @ObservedObject var vpn = VpnManager.shared

    private var snap: Snapshot { app.sampler.snap }
    private var isDark: Bool { pal.scheme == .dark }
    private var activeGreen: Color {
        isDark
            ? Color(red: 0.24, green: 0.85, blue: 0.56)
            : Color(red: 0.08, green: 0.56, blue: 0.34)
    }

    private var statusDotColor: Color {
        if !vpn.enabled { return .secondary.opacity(0.4) }
        if vpn.busy { return .orange }
        if vpn.connected { return activeGreen }
        return .secondary.opacity(0.45)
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
            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(on ? pal.accent.opacity(0.32) : pal.track.opacity(0.8), in: Capsule())
            .overlay(Capsule().stroke(on ? pal.accent.opacity(0.55) : Color.clear, lineWidth: 0.75))
            .overlay {
                HoverPad(tip: modeTip(target), captureHits: true, onClick: {
                    vpn.setMode(target)
                }, radius: 10)
            }
    }

    private func nodeTag(_ node: VpnNode) -> String {
        switch node.network {
        case "grpc": return "gRPC"
        case "xhttp", "splithttp": return "XHTTP"
        case "ws": return "WS"
        case "httpupgrade": return "HTTP"
        default: return "\(node.port)"
        }
    }

    private func nodeRow(_ node: VpnNode) -> some View {
        let isSelected = (vpn.selectedNode?.id == node.id)
        let tint = vpn.connected ? activeGreen : pal.accent
        return HStack(spacing: 6) {
            Circle()
                .fill(isSelected ? tint : .secondary.opacity(0.32))
                .frame(width: 5.5, height: 5.5)
            Text(compactVpnNodeName(node.name))
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(nodeTag(node))
                .font(.system(size: 9, weight: isSelected ? .medium : .regular, design: .monospaced))
                .foregroundStyle(isSelected ? Color.primary.opacity(0.78) : Color.secondary.opacity(0.7))
        }
        .padding(.horizontal, 7)
        .frame(height: 23)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? tint.opacity(isDark ? 0.18 : 0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isSelected ? tint.opacity(isDark ? 0.42 : 0.36) : Color.clear, lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .overlay {
            HoverPad(captureHits: true, onClick: {
                guard !vpn.busy else { return }
                vpn.selectNode(node.id)
            }, radius: 6)
        }
    }

    private var shortLocation: String? {
        guard snap.netGeo.location != "—" else { return nil }
        let parts = snap.netGeo.location
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.uppercased().hasPrefix("ZIP:") }
        guard !parts.isEmpty else { return nil }
        return parts.count >= 3 ? "\(parts[0]), \(parts[2])" : parts.joined(separator: ", ")
    }

    private func connRow(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(width: 13)
            Text(label)
                .font(Palette.tiny)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(1)
        }
    }

    private var refreshIPButton: some View {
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
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(app.fetchingIP ? pal.accent : .secondary)
                    .rotationEffect(.degrees(angle))
            }
        }
        .buttonStyle(.plain)
        .help("Refresh Public IP & Geolocation")
    }

    var body: some View {
        let pubIP = snap.netGeo.publicIPv4 != "—" ? snap.netGeo.publicIPv4 : snap.publicIP
        let cardTitle = vpn.enabled ? "VPN" : "CONNECTION"
        let cardIcon = vpn.enabled ? "lock.shield" : "globe"

        return Card(cardTitle, cardIcon, pal, fillHeight: true) {
            if vpn.enabled {
                if !vpn.binaryReady {
                    Text("Missing Xray in ~/Library/Application Support/Sino/bin")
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
                            .font(Palette.tiny.weight(.semibold).monospacedDigit())
                            .foregroundStyle(activeGreen)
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

                if vpn.nodes.isEmpty {
                    Text("No nodes. Open Settings → VPN.")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    let list = VStack(spacing: 2.5) {
                        ForEach(vpn.nodes) { node in
                            nodeRow(node)
                        }
                    }
                    if vpn.nodes.count > 4 {
                        ScrollView(.vertical, showsIndicators: false) { list }
                            .frame(height: 100)
                    } else {
                        list
                    }
                }

                Spacer(minLength: 0)
                Divider().padding(.vertical, 1)

                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 13)
                    Text(pubIP)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                    if let loc = shortLocation {
                        Text("· \(loc)")
                            .font(Palette.tiny)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    refreshIPButton
                }

                if snap.wifi {
                    let linkParts: [String] = [
                        snap.netSSID != "—" ? snap.netSSID : nil,
                        snap.netRSSI != 0 ? "\(snap.netRSSI) dBm" : nil,
                        snap.netTxRate > 0 ? "\(Int(round(snap.netTxRate))) Mbps" : nil
                    ].compactMap { $0 }
                    if !linkParts.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "wifi")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 13)
                            Text(linkParts.joined(separator: " · "))
                                .font(Palette.tiny.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                }

                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 13)
                    Text("Local \(snap.netIPv4)")
                        .font(Palette.tiny.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(snap.netInterface)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
            } else {
                VStack(spacing: 4) {
                    if snap.wifi && snap.netSSID != "—" {
                        connRow("wifi", "Wi-Fi", snap.netSSID)
                    }
                    if snap.wifi && (snap.netRSSI != 0 || snap.netTxRate > 0) {
                        let parts = [
                            snap.netRSSI != 0 ? "\(snap.netRSSI) dBm" : nil,
                            snap.netTxRate > 0 ? "\(Int(round(snap.netTxRate))) Mbps" : nil
                        ].compactMap { $0 }
                        connRow("antenna.radiowaves.left.and.right", "Link", parts.joined(separator: " · "))
                    }
                    Divider().padding(.vertical, 1)
                    connRow("globe", "Public IP", pubIP)
                    if let loc = shortLocation {
                        connRow("mappin.and.ellipse", "Location", loc)
                    }
                    if snap.netGeo.isp != "—" && !snap.netGeo.isp.isEmpty {
                        connRow("building.2", "ISP", snap.netGeo.isp)
                    }
                    connRow("network", "Local", "\(snap.netIPv4) · \(snap.netInterface)")
                }
                Spacer(minLength: 0)
                Divider().padding(.vertical, 1)
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Text("VPN is off")
                        .font(Palette.tiny)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Enable")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(pal.track.opacity(0.85), in: Capsule())
                        .overlay {
                            HoverPad(tip: "Open VPN settings", captureHits: true, onClick: {
                                app.openSettings(page: "vpn")
                            }, radius: 10)
                        }
                }
            }
        } headerTrailing: {
            if vpn.enabled {
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6, height: 6)
                    Text(vpn.busy ? "…" : (vpn.connected ? "Disconnect" : "Connect"))
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(vpn.connected ? activeGreen : .primary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(vpn.connected ? activeGreen.opacity(isDark ? 0.20 : 0.14) : pal.track.opacity(0.85), in: Capsule())
                .overlay(Capsule().stroke(vpn.connected ? activeGreen.opacity(0.5) : Color.clear, lineWidth: 0.75))
                .overlay {
                    HoverPad(captureHits: true, onClick: {
                        guard !vpn.busy else { return }
                        vpn.toggle()
                    }, radius: 10)
                }
            } else {
                refreshIPButton
            }
        }
    }
}
