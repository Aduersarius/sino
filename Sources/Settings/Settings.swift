import AppKit
import Carbon
import ServiceManagement
import SwiftUI

struct SettingsRoot: View {
    @ObservedObject var app: App
    @ObservedObject var prefs: Prefs
    @ObservedObject var sampler: Sampler
    @ObservedObject var updater = Updater.shared

    var page: String { app.settingsPage }
    var dark: Bool { app.currentScheme == .dark }

    var pageInfo: (title: String, icon: String, color: Color) {
        switch page {
        case "appear": return ("Appearance", "paintpalette.fill", Color(red: 1.0, green: 0.35, blue: 0.55))
        case "bar": return ("Menu Bar", "menubar.rectangle", Color(red: 0.20, green: 0.48, blue: 1.0))
        case "drop": return ("Dropdown", "rectangle.split.2x1", Color(red: 0.62, green: 0.35, blue: 0.95))
        case "toolbar": return ("Toolbar", "menubar.dock.rectangle", Color(red: 0.95, green: 0.55, blue: 0.15))
        case "fans": return ("Fans", "fan", Color(red: 0.20, green: 0.72, blue: 0.78))
        case "vpn": return ("VPN", "lock.shield.fill", Color(red: 0.16, green: 0.62, blue: 0.44))
        case "awake": return ("Sleep Prevention", "cup.and.saucer.fill", Color(red: 0.80, green: 0.36, blue: 0.20))
        case "about": return ("About", "info.circle.fill", Color(red: 0.20, green: 0.52, blue: 0.96))
        default: return ("General", "gearshape.fill", Color(red: 0.55, green: 0.55, blue: 0.58))
        }
    }

    var contentHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: pageInfo.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(pageInfo.color, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(pageInfo.title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.primary)
            Spacer()
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ZStack(alignment: .topLeading) {
                ScrollView {
                    pageBody
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 56)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 36)
                }
                .scrollContentBackground(.hidden)
                .contentMargins(.all, 0, for: .scrollContent)
                .mask(
                    VStack(spacing: 0) {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black.opacity(0.15), location: 0.35),
                                .init(color: .black.opacity(0.65), location: 0.65),
                                .init(color: .black, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 70)
                        Rectangle().fill(Color.black)
                    }
                )

                contentHeader
                    .padding(.top, 14)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 640, maxWidth: 640, minHeight: 480, maxHeight: .infinity)
        .background(Chrome.window(dark))
        .preferredColorScheme(app.currentScheme)
        .tint(Color(red: 0.04, green: 0.52, blue: 1.0))
    }

    @ViewBuilder
    var pageBody: some View {
        switch page {
        case "appear": appearancePage
        case "bar": barPage
        case "drop": dropdownPage
        case "toolbar": toolbarPage
        case "fans": fansPage
        case "vpn": VpnSettingsView(vpn: VpnManager.shared, dark: dark)
        case "awake": awakePage
        case "about": aboutPage
        default: generalPage
        }
    }


    var awakePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Shortcut") {
                row("Global shortcut") {
                    AwakeShortcutRow(prefs: prefs)
                }
                Divider().padding(.leading, 14)
                row("Right-click status bar to toggle") {
                    Toggle("", isOn: Binding(
                        get: { prefs.rightClickAwake },
                        set: { prefs.setRightClickAwake($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            section("Sleep") {
                row("Prevent display sleep") {
                    Toggle("", isOn: Binding(
                        get: { app.preventDisplaySleep },
                        set: { app.setPreventDisplaySleep($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                row("Prevent lid-close sleep (clamshell)") {
                    Toggle("", isOn: Binding(
                        get: { prefs.preventLidSleep },
                        set: { app.setPreventLidSleep($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                VStack(alignment: .leading, spacing: 6) {
                    Button("Remove system helpers…") { app.removeSystemHelpers() }
                    Text("Removes the pmset rule and the fan-control helper. Lid-close prevention and fan control stop working until you turn them on again.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                Divider().padding(.leading, 14)
                row("Turn the screen off when the lid closes") {
                    Toggle("", isOn: Binding(
                        get: { prefs.sleepDisplayOnLidClose },
                        set: { prefs.setSleepDisplayOnLidClose($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                row("Low Power Mode when lid closes") {
                    Toggle("", isOn: Binding(
                        get: { prefs.lowPowerOnLidClose },
                        set: { prefs.setLowPowerOnLidClose($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            section("Lid fold") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview").font(Chrome.text).foregroundStyle(.primary)
                    FoldPreviewCard()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }
        }
    }
    var generalPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Update") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Refresh interval").font(Chrome.text)
                        Spacer()
                        Text(String(format: "%.2fs", prefs.interval))
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Slider(
                        value: Binding(get: { prefs.interval }, set: { prefs.setInterval($0) }),
                        in: 0.25...5,
                        step: 0.25
                    )
                    Text("How often sensors are sampled.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            section("CPU") {
                row("Percentage scale") {
                    Picker("", selection: Binding(
                        get: { prefs.cpuProcMode },
                        set: { prefs.setCpuProcMode($0) }
                    )) {
                        Text("Total System (0-100%)").tag("total")
                        Text("Per-Core (Activity Monitor)").tag("perCore")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .clickHover()
                }
                Divider().padding(.leading, 14)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Processes count").font(Chrome.text)
                        Spacer()
                        Text("\(prefs.cpuProcCount)")
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Slider(
                        value: Binding(get: { Double(prefs.cpuProcCount) }, set: { prefs.setCpuProcCount(Int($0)) }),
                        in: 3...20,
                        step: 1
                    )
                    Text("Number of CPU-heavy processes to list in the CPU panel.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            section("Memory") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Processes count").font(Chrome.text)
                        Spacer()
                        Text("\(prefs.ramProcCount)")
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Slider(
                        value: Binding(get: { Double(prefs.ramProcCount) }, set: { prefs.setRamProcCount(Int($0)) }),
                        in: 3...20,
                        step: 1
                    )
                    Text("Number of memory-heavy processes to list in the RAM panel.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            section("System") {
                row("Smooth Animations") {
                    Toggle("", isOn: Binding(get: { prefs.animations }, set: { prefs.setAnimations($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                row("Launch at Login") {
                    Toggle("", isOn: Binding(get: { prefs.login }, set: { prefs.setLogin($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                row("Setup Guide") {
                    Button("Show Onboarding…") {
                        app.openOnboarding()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Divider().padding(.leading, 14)
                row("Quit Sino") {
                    Button("Quit") { NSApp.terminate(nil) }
                }
            }
            section("Toolbar") {
                row("Shortcut app 1") {
                    appRow(1)
                }
                Divider().padding(.leading, 14)
                row("Shortcut app 2") {
                    appRow(2)
                }
                Divider().padding(.leading, 14)
                row("Shortcut app 3") {
                    appRow(3)
                }
            }
        }
    }

    func appRow(_ slot: Int) -> some View {
        let path = prefs.customAppPath(slot: slot)
        return HStack(spacing: 8) {
            if let img = prefs.customAppIcon(slot: slot) {
                Image(nsImage: img).resizable().frame(width: 16, height: 16)
            }
            Text(path.isEmpty ? "None" : prefs.customAppName(slot: slot))
                .font(Chrome.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button(path.isEmpty ? "Choose" : "Change") { prefs.pickCustomApp(slot: slot) }
            if !path.isEmpty {
                Button("Clear") { prefs.clearCustomApp(slot: slot) }
            }
        }
    }

    var appearancePage: some View {
        let dark = app.currentScheme == .dark
        return VStack(alignment: .leading, spacing: 16) {
            section("Theme") {
                row("Appearance") {
                    Picker("", selection: Binding(get: { app.theme }, set: { app.setTheme($0) })) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .clickHover()
                }
            }
            section("Glass") {
                row("Material") {
                    Picker("", selection: Binding(
                        get: { prefs.frost },
                        set: { prefs.frost = $0; prefs.save() }
                    )) {
                        ForEach(Prefs.frosts, id: \.id) { f in
                            Text(f.title).tag(f.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .clickHover()
                }
                Divider().padding(.leading, 14)
                row("Behind window") {
                    Toggle("", isOn: Binding(
                        get: { prefs.frostBehind },
                        set: { prefs.frostBehind = $0; prefs.save() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Divider().padding(.leading, 14)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Tint intensity").font(Chrome.text)
                        Spacer()
                        Text(String(format: "%.0f%%", prefs.frostTint * 100))
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Slider(
                        value: Binding(get: { prefs.frostTint }, set: { prefs.frostTint = $0; prefs.save() }),
                        in: 0...0.5
                    )
                    Text("Darkens or tints the frosted plate.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            section("Colors") {
                colorRow("Outline", "outline", NSColor.labelColor.withAlphaComponent(0.22))
                Divider().padding(.leading, 14)
                colorRow("Glass tint", "tint", NSColor.black)
                Divider().padding(.leading, 14)
                colorRow("Card", "card", NSColor.white.withAlphaComponent(dark ? 0.10 : 0.62))
                Divider().padding(.leading, 14)
                colorRow("Card hover", "hover", dark
                    ? NSColor.white.withAlphaComponent(0.20)
                    : NSColor(srgbRed: 0.88, green: 0.93, blue: 1, alpha: 1))
                Divider().padding(.leading, 14)
                colorRow("Accent", "accent", NSColor(srgbRed: 0.04, green: 0.48, blue: 1, alpha: 1))
                Divider().padding(.leading, 14)
                colorRow("Bar track", "track", dark
                    ? NSColor.white.withAlphaComponent(0.12)
                    : NSColor.black.withAlphaComponent(0.08))
                Divider().padding(.leading, 14)
                colorRow("Battery", "green", NSColor(srgbRed: 0.40, green: 0.78, blue: 0.35, alpha: 1))
            }
            Button("Reset appearance") { prefs.resetAppearance() }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
    }

    func colorRow(_ title: String, _ key: String, _ fallback: NSColor) -> some View {
        row(title) {
            ColorPicker("", selection: prefs.colorBind(key, fallback: fallback), supportsOpacity: true)
                .labelsHidden()
                .frame(width: 48)
        }
    }

    var dropdownPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Layout") {
                row("Dropdown Style") {
                    Picker("", selection: Binding(
                        get: { prefs.dropLayout },
                        set: { prefs.setDropLayout($0) }
                    )) {
                        Text("Classic (v1)").tag("v1")
                        Text("Wide Pane (v2)").tag("v2")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }
                Text(prefs.dropLayout == "v2"
                     ? "Shows CPU, RAM, processes, GPU, storage, network, VPN, temperatures, fans, and battery on one wide pane with no second hover layer."
                     : "Shows a compact vertical column with secondary hover panels for each section.")
                    .font(Chrome.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            if prefs.dropLayout == "v1" {
                Text("Main Dropdown").font(Chrome.section)
                SettingsGroup {
                    DropOrderTable(prefs: prefs)
                        .frame(height: CGFloat(max(prefs.dropOrder.count, 1)) * 36)
                }
                Text("Drag to reorder cards in the main column. Toggle switches control card visibility.")
                    .font(Chrome.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                Text("Secondary Dropdown (Hover Panels)").font(Chrome.section).padding(.top, 4)
                SideSectionsConfigView(prefs: prefs)
            } else {
                Text("Process row counts and CPU percentage mode are configured under General.")
                    .font(Chrome.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    var barPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup {
                BarOrderTable(prefs: prefs)
                    .frame(height: CGFloat(max(prefs.barOrder.count, 1)) * 36)
            }
            Text("Drag to reorder chips. Toggle switches control chip visibility.")
                .font(Chrome.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            section("Actions") {
                row("Right-click to toggle Awake") {
                    Toggle("", isOn: Binding(
                        get: { prefs.rightClickAwake },
                        set: { prefs.setRightClickAwake($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    var toolbarPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup {
                ToolbarOrderTable(prefs: prefs)
                    .frame(height: CGFloat(max(prefs.toolbarOrder.count, 1)) * 36)
            }
            Text("Drag to reorder buttons. Settings button remains pinned on the right.")
                .font(Chrome.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    var fansPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            section("Control") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("", selection: Binding(
                        get: { app.fanMode },
                        set: { app.setFanMode($0) }
                    )) {
                        Text("Auto").tag(FanMode.auto)
                        Text("Manual").tag(FanMode.manual)
                        Text("Curve").tag(FanMode.curve)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(app.fanCtlBusy)
                    Text(fanModeCaption)
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                    if let err = app.fanCtlError {
                        Text(err)
                            .font(Chrome.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            section("Presets") {
                HStack(spacing: 8) {
                    Button("Silent") { prefs.applyFanPreset("silent", minRPM: fanLo, maxRPM: fanHi) }
                    Button("Balanced") { prefs.applyFanPreset("balanced", minRPM: fanLo, maxRPM: fanHi) }
                    Button("Full") { prefs.applyFanPreset("full", minRPM: fanLo, maxRPM: fanHi) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(app.fanCtlBusy)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            if app.fanMode == .curve {
                section("Curve") {
                    row("Sensor") {
                        Text(String(format: "Hottest %.0f °C → %.0f RPM", app.hottestTemp(), app.curveTarget()))
                            .font(Chrome.caption)
                            .foregroundStyle(.secondary)
                    }
                    FanCurveEditor(
                        points: prefs.fanCurve,
                        rpmLo: fanLo,
                        rpmHi: fanHi,
                        nowTemp: app.hottestTemp(),
                        nowRPM: app.curveTarget(),
                        dark: dark,
                        onChange: { i, t, r in prefs.setCurvePoint(i, temp: t, rpm: r) }
                    )
                    .frame(height: 176)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    Text("Drag the dots. X = °C, Y = RPM. Orange = now.")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
            }
            if app.fanMode == .manual {
                section("Speeds") {
                    if sampler.snap.fans.isEmpty {
                        Text("No fans reported.")
                            .font(Chrome.caption)
                            .foregroundStyle(.secondary)
                            .padding(14)
                    } else {
                        ForEach(sampler.snap.fans) { f in
                            fanSpeedRow(f)
                        }
                    }
                }
            }
            section("Helper") {
                row("SMC writer") {
                    Text(FanCtl.ready ? "Ready" : "Not installed")
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 14)
                row("Install") {
                    Button(FanCtl.ready ? "Reinstall…" : "Install…") {
                        app.installFanHelper()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(app.fanCtlBusy)
                }
            }
        }
    }

    var fanModeCaption: String {
        switch app.fanMode {
        case .auto: return "macOS/SMC picks RPM. Sino does not write."
        case .manual: return "Fixed RPM until you change it. Auto when Sino quits."
        case .curve: return "Hottest sensor → RPM. Auto when Sino quits."
        }
    }

    var fanLo: Double {
        let v = sampler.snap.fans.map(\.minRPM).min() ?? 2317
        return v > 500 ? v : 2317
    }

    var fanHi: Double {
        let v = sampler.snap.fans.map(\.maxRPM).max() ?? 6800
        return v > fanLo ? v : 6800
    }

    @ViewBuilder
    func fanSpeedRow(_ f: FanSample) -> some View {
        if f.id > 0 { Divider().padding(.leading, 14) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(f.name).font(Chrome.text)
                Spacer()
                Text("\(Int((app.fanTargets[f.id] ?? f.rpm).rounded())) RPM")
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Chrome.badge(dark), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            Slider(
                value: Binding(
                    get: { app.fanTargets[f.id] ?? f.rpm },
                    set: { app.setFanTarget(f.id, $0) }
                ),
                in: fanRange(f)
            )
            Text("Range \(Int(fanRange(f).lowerBound))–\(Int(fanRange(f).upperBound)) RPM")
                .font(Chrome.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    func fanRange(_ f: FanSample) -> ClosedRange<Double> {
        let lo = f.minRPM > 500 ? f.minRPM : 2000
        let hi = f.maxRPM > lo ? f.maxRPM : 6800
        return lo...hi
    }

    var aboutPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 8) {
                if let img = NSApp.applicationIconImage ?? NSImage(named: "AppIcon") {
                    Image(nsImage: img)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .shadow(color: .black.opacity(0.15), radius: 4, x: 0, y: 2)
                }
                Text("Sino")
                    .font(.system(size: 20, weight: .bold))
                Text("Made with ❤️ by Nikolay Golovin")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            section("Sino") {
                row("Version") {
                    Text(updater.current).font(Chrome.caption).foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 14)
                row("Updates") {
                    HStack(spacing: 8) {
                        if updater.isUpdating {
                            Text(updater.updateProgress ?? "Updating…")
                                .font(Chrome.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            if updater.downloadURL != nil {
                                Button("Update Now") { updater.performUpdate() }
                            }
                            Button("Check") { updater.check() }
                        }
                    }
                }
                Divider().padding(.leading, 14)
                row("Update notifications") {
                    Toggle("", isOn: Binding(get: { prefs.updateNotify }, set: { prefs.setUpdateNotify($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                if updater.status != "—" && !updater.isUpdating {
                    Text(updater.status)
                        .font(Chrome.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
                if updater.updateURL != nil {
                    Divider().padding(.leading, 14)
                    row("Release") {
                        Button("View on GitHub") { updater.openUpdate() }
                    }
                }
            }
            section("Source") {
                row("GitHub") {
                    Button("Aduersarius/sino") { openURL("https://github.com/Aduersarius/sino") }
                }
            }
            section("Contact") {
                row("Author") {
                    Text("Nikolay Golovin").font(Chrome.text).foregroundStyle(.secondary)
                }
                Divider().padding(.leading, 14)
                row("GitHub") {
                    Button("@Aduersarius") { openURL("https://github.com/Aduersarius") }
                }
            }
        }
    }

    func openURL(_ s: String) {
        if let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            nav("general", "General", "gearshape.fill", Color(red: 0.55, green: 0.55, blue: 0.58))
            nav("appear", "Appearance", "paintpalette.fill", Color(red: 1.0, green: 0.35, blue: 0.55))
            nav("bar", "Menu Bar", "menubar.rectangle", Color(red: 0.20, green: 0.48, blue: 1.0))
            nav("drop", "Dropdown", "rectangle.split.2x1", Color(red: 0.62, green: 0.35, blue: 0.95))
            nav("toolbar", "Toolbar", "menubar.dock.rectangle", Color(red: 0.95, green: 0.55, blue: 0.15))
            nav("fans", "Fans", "fan", Color(red: 0.20, green: 0.72, blue: 0.78))
            nav("vpn", "VPN", "lock.shield.fill", Color(red: 0.16, green: 0.62, blue: 0.44))
            nav("awake", "Sleep Prevention", "cup.and.saucer.fill", Color(red: 0.80, green: 0.36, blue: 0.20))
            nav("about", "About", "info.circle.fill", Color(red: 0.20, green: 0.52, blue: 0.96))
            Spacer(minLength: 0)
        }
        .padding(.top, 46)
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .frame(width: Chrome.rail, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Chrome.sidebar(dark))
        )
        .padding(.leading, 9)
        .padding(.vertical, 8)
    }

    func nav(_ id: String, _ title: String, _ icon: String, _ color: Color) -> some View {
        Button { app.selectSettingsPage(id) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(color, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(page == id ? Chrome.selected(dark) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .settingsHover(radius: 8)
    }

    func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            SettingsGroup { content() }
        }
    }

    func row<T: View>(_ title: String, @ViewBuilder trailing: () -> T) -> some View {
        SettingsRow(title: title, trailing: trailing)
    }
}
