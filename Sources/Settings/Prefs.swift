import AppKit
import Carbon
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct FanCurvePoint: Equatable {
    var temp: Double
    var rpm: Double
}

enum FanMode: String, Hashable {
    case auto, manual, curve
}

enum FanCurves {
    static func silent(min: Double, max: Double) -> [FanCurvePoint] {
        [FanCurvePoint(temp: 40, rpm: min), FanCurvePoint(temp: 82, rpm: min), FanCurvePoint(temp: 98, rpm: min + (max - min) * 0.4)]
    }
    static func balanced(min: Double, max: Double) -> [FanCurvePoint] {
        [FanCurvePoint(temp: 55, rpm: min), FanCurvePoint(temp: 78, rpm: min + (max - min) * 0.45), FanCurvePoint(temp: 96, rpm: max)]
    }
    static func full(min: Double, max: Double) -> [FanCurvePoint] {
        [FanCurvePoint(temp: 30, rpm: max), FanCurvePoint(temp: 60, rpm: max), FanCurvePoint(temp: 100, rpm: max)]
    }
    static func rpm(_ temp: Double, _ points: [FanCurvePoint]) -> Double {
        let p = points.sorted { $0.temp < $1.temp }
        guard let first = p.first, let last = p.last else { return 2317 }
        if temp <= first.temp { return first.rpm }
        if temp >= last.temp { return last.rpm }
        if p.count == 1 { return first.rpm }
        var m = [Double](repeating: 0, count: p.count)
        for i in 0..<p.count {
            if i == 0 {
                let dt = p[1].temp - p[0].temp
                m[i] = dt > 0.01 ? (p[1].rpm - p[0].rpm) / dt : 0
            } else if i == p.count - 1 {
                let dt = p[i].temp - p[i - 1].temp
                m[i] = dt > 0.01 ? (p[i].rpm - p[i - 1].rpm) / dt : 0
            } else {
                let dt = p[i + 1].temp - p[i - 1].temp
                m[i] = dt > 0.01 ? (p[i + 1].rpm - p[i - 1].rpm) / dt : 0
            }
        }
        for i in 0..<(p.count - 1) {
            let a = p[i], b = p[i + 1]
            if temp <= b.temp {
                let dt = max(0.01, b.temp - a.temp)
                let u = (temp - a.temp) / dt
                let u2 = u * u
                let u3 = u2 * u
                let v = (2 * u3 - 3 * u2 + 1) * a.rpm
                    + (u3 - 2 * u2 + u) * dt * m[i]
                    + (-2 * u3 + 3 * u2) * b.rpm
                    + (u3 - u2) * dt * m[i + 1]
                let lo = min(a.rpm, b.rpm), hi = max(a.rpm, b.rpm)
                return max(lo, min(hi, v))
            }
        }
        return last.rpm
    }
}

final class Prefs: ObservableObject {
    static let shared = Prefs()
    static let modules: [(id: String, title: String, icon: String)] = [
        ("cat", "Cat", "cat"),
        ("cpu", "CPU", "cpu"),
        ("ram", "RAM", "memorychip"),
        ("gpu", "GPU", "display"),
        ("storage", "Storage", "internaldrive"),
        ("net", "Network", "network"),
        ("fans", "Fans", "fan"),
        ("battery", "Battery", "battery.100percent")
    ]
    static let dropElements: [(id: String, title: String, icon: String)] = [
        ("cpu", "CPU", "cpu"),
        ("ram", "RAM", "memorychip"),
        ("gpu", "GPU", "display"),
        ("storage", "Storage", "internaldrive"),
        ("net", "Network", "network"),
        ("fans", "Fans", "fan"),
        ("battery", "Battery", "battery.100percent"),
        ("toolbar", "Toolbar", "menubar.dock.rectangle")
    ]
    static let sidePanels: [(id: String, title: String, icon: String)] = [
        ("cpu", "CPU", "cpu"),
        ("ram", "RAM", "memorychip"),
        ("gpu", "GPU", "display"),
        ("storage", "Storage", "internaldrive"),
        ("net", "Network", "network"),
        ("fans", "Fans", "fan"),
        ("battery", "Battery", "battery.100percent")
    ]
    static let sideSections: [String: [(id: String, title: String, icon: String)]] = [
        "cpu": [
            ("cores", "CPU Cores", "cpu"),
            ("procs", "CPU Usage", "square.grid.2x2"),
            ("gpu", "GPU Summary", "display")
        ],
        "ram": [
            ("memory", "Memory & Clean", "memorychip"),
            ("procs", "Processes", "square.grid.2x2")
        ],
        "gpu": [
            ("gpu", "GPU Details", "display")
        ],
        "storage": [
            ("activity", "Storage Activity", "externaldrive.connected.to.line.below"),
            ("volumes", "Volumes", "internaldrive")
        ],
        "net": [
            ("chart", "Bandwidth & Chart", "network"),
            ("vpn", "VPN", "lock.shield"),
            ("addresses", "Addresses & Geo", "globe"),
            ("wifi", "Wi-Fi", "wifi"),
            ("topProc", "Top Process", "square.grid.2x2")
        ],
        "fans": [
            ("fans", "Fan Speeds", "fan"),
            ("sensors", "Sensors", "thermometer")
        ],
        "battery": [
            ("battery", "Battery & Power", "battery.100percent"),
            ("energy", "Energy Usage", "bolt.fill")
        ]
    ]
    static let frosts: [(id: String, title: String)] = [
        ("hud", "HUD"),
        ("menu", "Menu"),
        ("popover", "Popover"),
        ("sidebar", "Sidebar"),
        ("header", "Header"),
        ("window", "Window")
    ]
    static let toolbarButtons: [(id: String, title: String, icon: String)] = [
        ("activity", "Activity Monitor", "waveform.path.ecg"),
        ("terminal", "Terminal", "terminal.fill"),
        ("interval", "Refresh Interval", "timer"),
        ("theme", "Theme", "sun.max.fill"),
        ("awake", "Awake", "cup.and.saucer.fill"),
        ("app1", "Shortcut App 1", "plus.app"),
        ("app2", "Shortcut App 2", "plus.app"),
        ("app3", "Shortcut App 3", "plus.app")
    ]

    @Published var interval: Double
    @Published var foldAngle: Double
    @Published var lowPowerOnLidClose: Bool
    @Published var sleepDisplayOnLidClose: Bool
    /// Whether Awake was holding the system open when the app last ran.
    @Published var awakeActive: Bool
    /// Absolute end of a timed Awake session, 0 when it was indefinite.
    @Published var awakeUntil: Double
    @Published var foldJitter: Double
    @Published var foldBlur: Double
    @Published var foldBlurStrength: Double
    @Published var foldMode: String
    var foldBlurOnly: Bool { foldMode == "blur" }
    @Published var bar: Set<String>
    @Published var barOrder: [String]
    @Published var drop: Set<String>
    @Published var dropOrder: [String]
    @Published var dropLayout: String
    @Published var sideOrder: [String: [String]]
    @Published var sideHidden: Set<String>
    @Published var expandedAccordionPanel: String? = "cpu"
    @Published var toolbar: Set<String>
    @Published var toolbarOrder: [String]
    @Published var login: Bool
    @Published var colors: [String: [Double]]
    @Published var frost: String
    @Published var frostTint: Double
    @Published var frostBehind: Bool
    @Published var customApp: String
    @Published var customApp2: String
    @Published var customApp3: String
    @Published var cpuProcMode: String // "total" (0-100%) or "perCore" (100% per core)
    @Published var cpuProcCount: Int
    @Published var ramProcCount: Int
    @Published var awakeShortcutKeyCode: Int
    @Published var awakeShortcutModifiers: UInt
    @Published var rightClickAwake: Bool
    @Published var preventDisplaySleep: Bool
    @Published var preventLidSleep: Bool
    @Published var animations: Bool
    @Published var updateNotify: Bool
    @Published var updateBanner: Bool
    @Published var hasCompletedOnboarding: Bool
    @Published var fanCurve: [FanCurvePoint]

    private init() {
        let d = UserDefaults.standard
        interval = (d.object(forKey: "sino.interval") ?? d.object(forKey: "pulse.interval")) as? Double ?? 1
        foldAngle = d.object(forKey: "sino.foldAngle") as? Double ?? 105
        lowPowerOnLidClose = d.object(forKey: "sino.lowPowerOnLidClose") as? Bool ?? false
        sleepDisplayOnLidClose = d.object(forKey: "sino.sleepDisplayOnLidClose") as? Bool ?? false
        awakeActive = d.object(forKey: "sino.awakeActive") as? Bool ?? false
        awakeUntil = d.object(forKey: "sino.awakeUntil") as? Double ?? 0
        foldJitter = d.object(forKey: "sino.foldJitter") as? Double ?? 0
        foldBlur = d.object(forKey: "sino.foldBlur") as? Double ?? 0.35
        foldBlurStrength = d.object(forKey: "sino.foldBlurStrength") as? Double ?? 0.55
        foldMode = d.string(forKey: "sino.foldMode")
            ?? ((d.object(forKey: "sino.foldBlurOnly") as? Bool ?? false) ? "blur" : "fold")
        cpuProcMode = d.string(forKey: "sino.cpuProcMode") ?? d.string(forKey: "pulse.cpuProcMode") ?? "total"
        cpuProcCount = (d.object(forKey: "sino.cpuProcCount") ?? d.object(forKey: "pulse.cpuProcCount")) as? Int ?? 5
        ramProcCount = (d.object(forKey: "sino.ramProcCount") ?? d.object(forKey: "pulse.ramProcCount")) as? Int ?? 10
        awakeShortcutKeyCode = (d.object(forKey: "sino.awakeShortcutKeyCode") ?? d.object(forKey: "pulse.awakeShortcutKeyCode")) as? Int ?? kVK_ANSI_A
        awakeShortcutModifiers = (d.object(forKey: "sino.awakeShortcutModifiers") ?? d.object(forKey: "pulse.awakeShortcutModifiers")) as? UInt ?? UInt(controlKey | optionKey)
        var barSet = Set(d.stringArray(forKey: "sino.bar") ?? d.stringArray(forKey: "pulse.bar") ?? ["cat", "ram", "cpu"])
        let ids = Prefs.modules.map(\.id)
        var order = d.stringArray(forKey: "sino.barOrder") ?? d.stringArray(forKey: "pulse.barOrder") ?? []
        order = order.filter { ids.contains($0) }
        for id in ids where !order.contains(id) { order.append(id) }
        // ponytail: one-shot — sit the cat on the left; toggle stays in Menu Bar
        if d.object(forKey: "sino.catChip") == nil {
            barSet.insert("cat")
            if let i = order.firstIndex(of: "cat") { order.remove(at: i) }
            order.insert("cat", at: 0)
            d.set(true, forKey: "sino.catChip")
            d.set(Array(barSet), forKey: "sino.bar")
            d.set(order, forKey: "sino.barOrder")
        }
        bar = barSet
        barOrder = order
        let dropIds = Prefs.dropElements.map(\.id)
        var dOrder = d.stringArray(forKey: "sino.dropOrder") ?? []
        dOrder = dOrder.filter { dropIds.contains($0) }
        for id in dropIds where !dOrder.contains(id) { dOrder.append(id) }
        dropOrder = dOrder
        let rawDropLayout = d.string(forKey: "sino.dropLayout") ?? "v1"
        dropLayout = (rawDropLayout == "v2") ? "v2" : "v1"
        var dSet = Set(d.stringArray(forKey: "sino.drop") ?? d.stringArray(forKey: "pulse.drop") ?? dropIds)
        if d.object(forKey: "sino.dropOrder") == nil {
            dSet.insert("toolbar")
        }
        drop = dSet.isEmpty ? ["cpu"] : dSet

        var sOrder = (d.object(forKey: "sino.sideOrder") as? [String: [String]]) ?? [:]
        for (k, items) in Prefs.sideSections {
            let validIds = items.map(\.id)
            if sOrder[k] == nil {
                sOrder[k] = validIds
            } else {
                var cur = sOrder[k]!.filter { validIds.contains($0) }
                for id in validIds where !cur.contains(id) { cur.append(id) }
                sOrder[k] = cur
            }
        }
        sideOrder = sOrder
        sideHidden = Set(d.stringArray(forKey: "sino.sideHidden") ?? [])
        let toolIds = Prefs.toolbarButtons.map(\.id)
        toolbar = Set(d.stringArray(forKey: "sino.toolbar") ?? toolIds)
        var tOrder = d.stringArray(forKey: "sino.toolbarOrder") ?? []
        tOrder = tOrder.filter { toolIds.contains($0) }
        for id in toolIds where !tOrder.contains(id) { tOrder.append(id) }
        toolbarOrder = tOrder
        login = (d.object(forKey: "sino.login") ?? d.object(forKey: "pulse.login")) as? Bool ?? false
        var cols = (d.object(forKey: "sino.colors") ?? d.object(forKey: "pulse.colors")) as? [String: [Double]] ?? [:]
        if cols["outline"] == nil, (d.object(forKey: "sino.strokeA") ?? d.object(forKey: "pulse.strokeA")) != nil {
            cols["outline"] = [
                d.double(forKey: "sino.strokeR"),
                d.double(forKey: "sino.strokeG"),
                d.double(forKey: "sino.strokeB"),
                d.double(forKey: "sino.strokeA")
            ]
        }
        colors = cols
        frost = d.string(forKey: "sino.frost") ?? d.string(forKey: "pulse.frost") ?? "hud"
        frostTint = (d.object(forKey: "sino.frostTint") ?? d.object(forKey: "pulse.frostTint")) as? Double ?? 0
        frostBehind = (d.object(forKey: "sino.frostBehind") ?? d.object(forKey: "pulse.frostBehind")) as? Bool ?? true
        customApp = d.string(forKey: "sino.customApp") ?? d.string(forKey: "pulse.customApp") ?? ""
        customApp2 = d.string(forKey: "sino.customApp2") ?? d.string(forKey: "pulse.customApp2") ?? ""
        customApp3 = d.string(forKey: "sino.customApp3") ?? d.string(forKey: "pulse.customApp3") ?? ""
        rightClickAwake = (d.object(forKey: "sino.rightClickAwake") ?? d.object(forKey: "pulse.rightClickAwake")) as? Bool ?? false
        preventDisplaySleep = (d.object(forKey: "sino.preventDisplaySleep") ?? d.object(forKey: "pulse.preventDisplaySleep")) as? Bool ?? true
        preventLidSleep = (d.object(forKey: "sino.preventLidSleep") ?? d.object(forKey: "pulse.preventLidSleep")) as? Bool ?? true
        animations = (d.object(forKey: "sino.animations") ?? d.object(forKey: "pulse.animations")) as? Bool ?? true
        updateNotify = (d.object(forKey: "sino.updateNotify") ?? d.object(forKey: "pulse.updateNotify")) as? Bool ?? true
        updateBanner = (d.object(forKey: "sino.updateBanner") ?? d.object(forKey: "pulse.updateBanner")) as? Bool ?? true
        hasCompletedOnboarding = (d.object(forKey: "sino.hasCompletedOnboarding") ?? d.object(forKey: "pulse.hasCompletedOnboarding")) as? Bool ?? false
        if let raw = d.array(forKey: "sino.fanCurve") as? [[Double]], raw.count >= 3 {
            fanCurve = raw.prefix(3).map { FanCurvePoint(temp: $0[0], rpm: $0[1]) }
        } else {
            fanCurve = FanCurves.balanced(min: 2317, max: 6800)
        }
        if bar.isEmpty { bar = ["ram", "cpu"] }
        if drop.isEmpty { drop = ["cpu"] }
        if d.object(forKey: "sino.frost.light") == nil && d.object(forKey: "pulse.frost.light") == nil { writeSlot(false) }
        if d.object(forKey: "sino.frost.dark") == nil && d.object(forKey: "pulse.frost.dark") == nil { writeSlot(true) }
        loadSlot()
    }

    func isDark() -> Bool {
        let t = UserDefaults.standard.string(forKey: "theme") ?? "system"
        if t == "light" { return false }
        if t == "dark" { return true }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    func writeSlot(_ dark: Bool? = nil) {
        let s = (dark ?? isDark()) ? "dark" : "light"
        let d = UserDefaults.standard
        d.set(frost, forKey: "sino.frost.\(s)")
        d.set(frostTint, forKey: "sino.frostTint.\(s)")
        d.set(frostBehind, forKey: "sino.frostBehind.\(s)")
        d.set(colors, forKey: "sino.colors.\(s)")
    }

    func loadSlot(_ dark: Bool? = nil) {
        let s = (dark ?? isDark()) ? "dark" : "light"
        let d = UserDefaults.standard
        frost = d.string(forKey: "sino.frost.\(s)") ?? d.string(forKey: "pulse.frost.\(s)") ?? frost
        frostTint = (d.object(forKey: "sino.frostTint.\(s)") ?? d.object(forKey: "pulse.frostTint.\(s)")) as? Double ?? frostTint
        frostBehind = (d.object(forKey: "sino.frostBehind.\(s)") ?? d.object(forKey: "pulse.frostBehind.\(s)")) as? Bool ?? frostBehind
        if let c = (d.object(forKey: "sino.colors.\(s)") ?? d.object(forKey: "pulse.colors.\(s)")) as? [String: [Double]] { colors = c }
    }

    func save() {
        let d = UserDefaults.standard
        d.set(interval, forKey: "sino.interval")
        d.set(foldAngle, forKey: "sino.foldAngle")
        d.set(lowPowerOnLidClose, forKey: "sino.lowPowerOnLidClose")
        d.set(sleepDisplayOnLidClose, forKey: "sino.sleepDisplayOnLidClose")
        d.set(awakeActive, forKey: "sino.awakeActive")
        d.set(awakeUntil, forKey: "sino.awakeUntil")
        d.set(foldJitter, forKey: "sino.foldJitter")
        d.set(foldBlur, forKey: "sino.foldBlur")
        d.set(foldBlurStrength, forKey: "sino.foldBlurStrength")
        d.set(foldMode, forKey: "sino.foldMode")
        d.set(Array(bar), forKey: "sino.bar")
        d.set(barOrder, forKey: "sino.barOrder")
        d.set(Array(drop), forKey: "sino.drop")
        d.set(dropOrder, forKey: "sino.dropOrder")
        d.set(dropLayout, forKey: "sino.dropLayout")
        d.set(sideOrder, forKey: "sino.sideOrder")
        d.set(Array(sideHidden), forKey: "sino.sideHidden")
        d.set(Array(toolbar), forKey: "sino.toolbar")
        d.set(toolbarOrder, forKey: "sino.toolbarOrder")
        d.set(login, forKey: "sino.login")
        d.set(colors, forKey: "sino.colors")
        d.set(frost, forKey: "sino.frost")
        d.set(frostTint, forKey: "sino.frostTint")
        d.set(frostBehind, forKey: "sino.frostBehind")
        d.set(customApp, forKey: "sino.customApp")
        d.set(customApp2, forKey: "sino.customApp2")
        d.set(customApp3, forKey: "sino.customApp3")
        d.set(cpuProcMode, forKey: "sino.cpuProcMode")
        d.set(cpuProcCount, forKey: "sino.cpuProcCount")
        d.set(ramProcCount, forKey: "sino.ramProcCount")
        d.set(rightClickAwake, forKey: "sino.rightClickAwake")
        d.set(preventDisplaySleep, forKey: "sino.preventDisplaySleep")
        d.set(preventLidSleep, forKey: "sino.preventLidSleep")
        d.set(animations, forKey: "sino.animations")
        d.set(updateNotify, forKey: "sino.updateNotify")
        d.set(updateBanner, forKey: "sino.updateBanner")
        d.set(fanCurve.map { [$0.temp, $0.rpm] }, forKey: "sino.fanCurve")
        writeSlot()
    }

    func setCurvePoint(_ i: Int, temp: Double? = nil, rpm: Double? = nil) {
        guard fanCurve.indices.contains(i) else { return }
        var pts = fanCurve
        if let temp { pts[i].temp = min(105, max(30, temp)) }
        if let rpm { pts[i].rpm = rpm }
        fanCurve = pts
        save()
        App.shared.reassertFans()
    }

    func applyFanPreset(_ id: String, minRPM: Double, maxRPM: Double) {
        switch id {
        case "silent": fanCurve = FanCurves.silent(min: minRPM, max: maxRPM)
        case "full": fanCurve = FanCurves.full(min: minRPM, max: maxRPM)
        default: fanCurve = FanCurves.balanced(min: minRPM, max: maxRPM)
        }
        save()
        App.shared.setFanMode(.curve)
    }

    func barBind(_ id: String) -> Binding<Bool> {
        Binding(
            get: { self.bar.contains(id) },
            set: { on in
                if on { self.bar.insert(id) }
                else {
                    self.bar.remove(id)
                    if self.bar.isEmpty { self.bar.insert("cpu") }
                }
                self.save()
            }
        )
    }

    func toolbarBind(_ id: String) -> Binding<Bool> {
        Binding(
            get: { self.toolbar.contains(id) },
            set: { on in
                if on { self.toolbar.insert(id) }
                else { self.toolbar.remove(id) }
                self.save()
            }
        )
    }

    func moveBarIndex(from i: Int, to j: Int) {
        guard i != j, barOrder.indices.contains(i), barOrder.indices.contains(j) else { return }
        barOrder.move(fromOffsets: IndexSet(integer: i), toOffset: j > i ? j + 1 : j)
    }

    func setDropLayout(_ mode: String) {
        let normalized = (mode == "v2") ? "v2" : "v1"
        guard dropLayout != normalized else { return }
        dropLayout = normalized
        save()
        App.shared.blurProcSearch()
        App.shared.hideDetail()
        if App.shared.dropOpen {
            App.shared.sizePopover()
            DispatchQueue.main.async {
                guard App.shared.dropOpen else { return }
                App.shared.sizePopover()
            }
        }
    }

    func dropBind(_ id: String) -> Binding<Bool> {
        Binding(
            get: { self.drop.contains(id) },
            set: { on in
                if on { self.drop.insert(id) }
                else {
                    self.drop.remove(id)
                    if self.drop.isEmpty { self.drop.insert("cpu") }
                }
                self.save()
            }
        )
    }

    func sideBind(_ panel: String, _ sectionId: String) -> Binding<Bool> {
        let key = "\(panel):\(sectionId)"
        return Binding(
            get: { !self.sideHidden.contains(key) },
            set: { on in
                if on { self.sideHidden.remove(key) }
                else { self.sideHidden.insert(key) }
                self.save()
            }
        )
    }

    func isSideVisible(_ panel: String, _ sectionId: String) -> Bool {
        !sideHidden.contains("\(panel):\(sectionId)")
    }

    var frostMaterial: NSVisualEffectView.Material {
        switch frost {
        case "menu": return .menu
        case "popover": return .popover
        case "sidebar": return .sidebar
        case "header": return .headerView
        case "window": return .windowBackground
        default: return .hudWindow
        }
    }

    func nsColor(_ key: String, fallback: NSColor) -> NSColor {
        guard let v = colors[key], v.count == 4, v[3] >= 0 else { return fallback }
        return NSColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: v[3])
    }

    func swiftColor(_ key: String, fallback: NSColor) -> Color {
        Color(nsColor: nsColor(key, fallback: fallback))
    }

    func colorBind(_ key: String, fallback: NSColor) -> Binding<Color> {
        Binding(
            get: { self.swiftColor(key, fallback: fallback) },
            set: { c in
                let ns = NSColor(c).usingColorSpace(.sRGB) ?? fallback
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                ns.getRed(&r, green: &g, blue: &b, alpha: &a)
                self.colors[key] = [Double(r), Double(g), Double(b), Double(a)]
                self.save()
                App.shared.applyStroke()
            }
        )
    }

    var strokeNS: NSColor {
        nsColor("outline", fallback: NSColor.labelColor.withAlphaComponent(0.22))
    }

    /// "fold" (iPhone-Duo style), "blur" (progressive whole-screen blur) or "off". Both animated
    /// modes read the screen, so the stream is only needed while one of them is armed.
    func setFoldMode(_ v: String) {
        guard v != foldMode, ["fold", "blur", "off"].contains(v) else { return }
        foldMode = v
        save()
        App.shared.refreshLidFeatures()
        // Off stops the animation, not the lid monitoring that screen-off and Low Power use.
        if App.shared.isAwakeActive, preventLidSleep {
            LidFold.shared.start()
        }
        if v == "off" {
            LidFold.shared.stopAnimations()
        }
    }

    /// How far the blur mode softens the screen at full closure.
    func setFoldBlurStrength(_ v: Double) {
        foldBlurStrength = min(1, max(0, v))
        save()
    }

    /// Frost strength, 0 = clear, 1 = the reference's heavy glass.
    func setFoldBlur(_ v: Double) {
        foldBlur = min(1, max(0, v))
        save()
    }

    /// Degrees of lid movement ignored before the fold redraws. 0 redraws on every report.
    func setFoldJitter(_ v: Double) {
        foldJitter = min(5, max(0, v))
        save()
    }

    func setAwakeActive(_ on: Bool) {
        guard on != awakeActive else { return }
        awakeActive = on
        if !on { awakeUntil = 0 }
        save()
    }

    func setAwakeUntil(_ when: Double) {
        awakeUntil = when
        save()
    }

    func setSleepDisplayOnLidClose(_ on: Bool) {
        sleepDisplayOnLidClose = on
        save()
        App.shared.refreshLidFeatures()
    }

    func setLowPowerOnLidClose(_ on: Bool) {
        lowPowerOnLidClose = on
        save()
    }

    /// Lid angle at which the fold starts. The fold begins 4° below it (FoldGate).
    func setFoldAngle(_ v: Double) {
        foldAngle = min(135, max(75, v))
        save()
    }

    func setInterval(_ v: Double) {
        interval = min(5, max(0.25, v))
        save()
        App.shared.sampler.setInterval(interval)
    }

    func setCpuProcMode(_ m: String) {
        cpuProcMode = m
        save()
    }

    func setCpuProcCount(_ v: Int) {
        cpuProcCount = max(3, min(30, v))
        save()
    }

    func setRamProcCount(_ v: Int) {
        ramProcCount = max(3, min(30, v))
        save()
    }

    func setAwakeShortcut(keyCode: Int, modifiers: UInt) {
        awakeShortcutKeyCode = keyCode
        awakeShortcutModifiers = modifiers
        let d = UserDefaults.standard
        d.set(keyCode, forKey: "sino.awakeShortcutKeyCode")
        d.set(modifiers, forKey: "sino.awakeShortcutModifiers")
        HotKeyManager.shared.update(keyCode: keyCode, modifiers: modifiers)
    }

    func setRightClickAwake(_ on: Bool) {
        rightClickAwake = on
        save()
    }

    func setPreventDisplaySleep(_ on: Bool) {
        preventDisplaySleep = on
        save()
    }

    func setPreventLidSleep(_ on: Bool) {
        preventLidSleep = on
        save()
    }

    func setAnimations(_ on: Bool) {
        animations = on
        save()
    }

    func setUpdateNotify(_ on: Bool) {
        updateNotify = on
        updateBanner = on
        save()
    }

    func setUpdateBanner(_ on: Bool) {
        updateBanner = on
        save()
    }

    func setHasCompletedOnboarding(_ on: Bool) {
        hasCompletedOnboarding = on
        UserDefaults.standard.set(on, forKey: "sino.hasCompletedOnboarding")
    }

    func setLogin(_ on: Bool) {
        login = on
        save()
        if #available(macOS 13.0, *) {
            do {
                if on { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {}
        }
    }

    func resetAppearance() {
        colors = [:]
        frost = "hud"
        frostTint = 0
        frostBehind = true
        save()
        App.shared.applyStroke()
    }

    func customAppPath(slot: Int = 1) -> String {
        slot == 3 ? customApp3 : (slot == 2 ? customApp2 : customApp)
    }

    func customAppName(slot: Int = 1) -> String {
        let path = customAppPath(slot: slot)
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private var customAppIconCache: [String: NSImage] = [:]

    func customAppIcon(slot: Int = 1) -> NSImage? {
        let path = customAppPath(slot: slot)
        guard !path.isEmpty else { return nil }
        if let cached = customAppIconCache[path] { return cached }
        let raw = NSWorkspace.shared.icon(forFile: path)
        let img: NSImage
        if let best = raw.representations.max(by: { $0.pixelsWide < $1.pixelsWide }), best.pixelsWide >= 64 {
            let scaled = NSImage(size: NSSize(width: 32, height: 32))
            scaled.addRepresentation(best)
            img = scaled
        } else {
            img = raw
        }
        customAppIconCache[path] = img
        return img
    }

    var customAppName: String { customAppName(slot: 1) }
    var customAppIcon: NSImage? { customAppIcon(slot: 1) }

    func pickCustomApp(slot: Int = 1) {
        let wasAccessory = NSApp.activationPolicy() == .accessory
        if wasAccessory {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)

        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = "Choose"
        p.message = "App for the dropdown toolbar"
        let res = p.runModal()

        if wasAccessory && App.shared.settingsWC == nil {
            NSApp.setActivationPolicy(.accessory)
        }

        guard res == .OK, let url = p.url else { return }
        customAppIconCache.removeValue(forKey: customAppPath(slot: slot))
        customAppIconCache.removeValue(forKey: url.path)
        if slot == 3 {
            customApp3 = url.path
        } else if slot == 2 {
            customApp2 = url.path
        } else {
            customApp = url.path
        }
        save()
    }

    func clearCustomApp(slot: Int = 1) {
        customAppIconCache.removeValue(forKey: customAppPath(slot: slot))
        if slot == 3 {
            customApp3 = ""
        } else if slot == 2 {
            customApp2 = ""
        } else {
            customApp = ""
        }
        save()
    }
}
