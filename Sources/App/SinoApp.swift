import AppKit
import Carbon
import Combine
import IOKit.pwr_mgt
import SwiftUI

@main
enum Sino {
    static func main() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.lov3u.sino"
        let myPID = ProcessInfo.processInfo.processIdentifier
        let siblings = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID }

        if !siblings.isEmpty {
            // Already running: activate existing instance and exit
            if #available(macOS 14.0, *) {
                siblings.first?.activate()
            } else {
                siblings.first?.activate(options: [.activateIgnoringOtherApps])
            }
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = App.shared
        app.run()
    }
}

final class App: NSObject, NSApplicationDelegate, ObservableObject {
    static let shared = App()
    let sampler = Sampler()
    let prefs = Prefs.shared
    @Published var theme: String = UserDefaults.standard.string(forKey: "theme") ?? "system"
    @Published var settingsPage = "general"
    @Published var panel: Panel?
    @Published var lowPowerMode = false
    @Published var lpmBusy = false
    @Published var fetchingIP = false
    @Published var confirmingKillPid: pid_t? = nil
    @Published var vanish: [pid_t: Date] = [:]
    @Published var vanishGhosts: [pid_t: ProcSample] = [:]
    @Published var killedIds: Set<pid_t> = []
    @Published var procQuery = ""
    @Published var procSearchFocused = false
    var activeKillButton: NSView?
    @Published var isAwakeActive = false
    @Published var awakeRemainingSeconds: Int? = nil // nil = indefinite
    @Published var fanMode: FanMode = .auto
    @Published var fanTargets: [Int: Double] = [:]
    @Published var fanCtlBusy = false
    @Published var fanCtlError: String? = nil
    var fanHold: Timer?
    let fanQueue = DispatchQueue(label: "com.lov3u.sino.fanctl", qos: .userInitiated)
    var fanGen: UInt64 = 0
    var fanReassertInFlight = false
    var awakeAssertionID: IOPMAssertionID = 0
    var awakeTimer: Timer? = nil
    enum Panel: String, Equatable, CaseIterable { case cpu, ram, storage, net, fans, battery, gpu }
    // ponytail: screen rect of each main-column card → detail Y
    var cardFrames: [Panel: NSRect] = [:]

    var item: NSStatusItem!
    var drop: NSPanel!
    var host: NSHostingController<AnyView>!
    var detail: NSPanel!
    var detailHost: NSHostingController<AnyView>!
    var detailBuilt = false
    var extra: ExtraView!
    var bag = Set<AnyCancellable>()
    var hidePanel: DispatchWorkItem?
    var clickMon: Any?
    var barClickMon: Any?
    var dropClickMon: Any?
    var flashTimer: Timer?
    var catchers: [NSPanel] = []
    var hoverMon: Any?
    var settingsWC: NSWindowController?
    var onboardingWC: NSWindowController?
    var settingsCloseObs: NSObjectProtocol?
    var onboardingCloseObs: NSObjectProtocol?
    @Published var dropOpen = false
    var ignoreClicksUntil = Date.distantPast
    var lastDark = false
    var appearObs: NSKeyValueObservation?
    var lastChips: [MenuChip] = []
    var catTimer: Timer?
    var lastCatFrame = -1
    var sizeScheduled = false
    var lastV2ShapeKey = ""
    var forwardingClick = false
    lazy var procFieldHost = ProcFieldHost()

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyTheme()
        lastDark = currentScheme == .dark
        refreshLowPowerMode()
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refreshLowPowerMode()
        }
        if let idx = CommandLine.arguments.firstIndex(of: "--render-settings-png"), idx + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[idx + 1]
            if let pageIndex = CommandLine.arguments.firstIndex(of: "--page"),
               pageIndex + 1 < CommandLine.arguments.count {
                selectSettingsPage(CommandLine.arguments[pageIndex + 1])
            }
            openSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                if let w = self?.settingsWC?.window, let view = w.contentView {
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: out))
                        print("Saved to \(out)")
                    }
                }
                exit(0)
            }
            return
        } else if CommandLine.arguments.contains("--skylight-transform") {
            SkyLightProbe.windowTransformDemo()
        } else if CommandLine.arguments.contains("--skylight-probe") {
            SkyLightProbe.run()
            exit(0)
        } else if CommandLine.arguments.contains("--right-click-demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.demoClosedPulse()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    foldLog("demo: right-click with the lid shut")
                    _ = self.handleAwakeRightClick()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    foldLog("demo: right-click with the lid open")
                    LidFold.shared.receiveForDemo(100)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        _ = self.handleAwakeRightClick()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
                    }
                }
            }
        } else if CommandLine.arguments.contains("--closed-pulse") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.demoClosedPulse()
            }
        } else if CommandLine.arguments.contains("--close-stop-awake") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.demoGesture(stopAwakeInClosed: true)
            }
        } else if CommandLine.arguments.contains("--stop-awake") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.stopAwake()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    foldLog("stop-awake done, SleepDisabled \(PMSetHelper.isSleepDisabled)")
                    exit(0)
                }
            }
        } else if CommandLine.arguments.contains("--blur-churn") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.demoChurn()
            }
        } else if CommandLine.arguments.contains("--fold-stop-mid") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.demoGesture(stopMidway: true)
            }
        } else if CommandLine.arguments.contains("--fold-close") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.demoGesture()
            }
        } else if CommandLine.arguments.contains("--fold-demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LidFold.shared.preview(seconds: 8)
            }
        } else if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.openSettings()
            }
        }
        appearObs = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            guard let self, self.theme == "system" else { return }
            let dark = self.currentScheme == .dark
            guard dark != self.lastDark else { return }
            self.prefs.writeSlot(self.lastDark)
            self.lastDark = dark
            self.prefs.loadSlot(dark)
            self.applyStroke()
            self.lastChips = []
            self.refreshMenu()
        }
        Updater.shared.start()
        HotKeyManager.shared.update(keyCode: prefs.awakeShortcutKeyCode, modifiers: prefs.awakeShortcutModifiers)
        if let img = NSImage(named: "AppIcon") { NSApp.applicationIconImage = img }
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Sino", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Sino", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            // Quitting must hand the lid back: `disablesleep` outlives the process otherwise.
            self?.stopAwake(resetPMSet: true, sync: true, keepPersisted: true, reason: "terminate",
                            forceReset: true)
            self?.releaseFans(sync: true)
            VpnManager.shared.stopSync()
        }
        _ = VpnManager.shared
        syncLidFold()
        if prefs.awakeActive {
            // A timed session must not come back as indefinite: resume only what is left of it,
            // and let an expired one die quietly.
            let remaining = prefs.awakeUntil > 0 ? prefs.awakeUntil - Date().timeIntervalSince1970 : nil
            if let remaining, remaining <= 0 {
                prefs.setAwakeActive(false)
                // An expired session owns nothing: clear any leftover, whatever the toggle says.
                PMSetHelper.setSleepDisabled(false)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.startAwake(duration: remaining)
                }
            }
        } else {
            // No session to resume: any `disablesleep` left behind would stop the lid from ever
            // sleeping, so clear it without asking the current state.
            PMSetHelper.setSleepDisabled(false)
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        extra = ExtraView(frame: NSRect(x: 0, y: 0, width: 70, height: 22))
        // ponytail: chips live in button.image so NSStatusBarButton.highlight is visible
        barClickMon = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] e in
            guard let self, let button = self.item.button, e.window == button.window else { return e }
            let p = button.convert(e.locationInWindow, from: nil)
            guard button.bounds.contains(p) else { return e }
            if e.type == .rightMouseDown {
                foldLog("status item right-click delivered")
                return self.handleAwakeRightClick() ? nil : e
            }
            if e.type == .leftMouseDown {
                self.toggle()
                return nil
            }
            if self.dropOpen { self.holdHighlight() }
            return e
        }

        host = NSHostingController(rootView: AnyView(Color.clear))
        drop = makeGlass(host, size: NSSize(width: 268, height: 400))
        detailHost = NSHostingController(rootView: AnyView(Color.clear))
        detail = makeGlass(detailHost, size: NSSize(width: 268, height: 400))
        primeHUD(drop)
        primeHUD(detail)

        sampler.$snap
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.dropOpen {
                    self.objectWillChange.send()
                }
                self.refreshMenu()
            }
            .store(in: &bag)
        prefs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.objectWillChange.send()
                self.applyStroke()
                self.lastChips = []
                self.refreshMenu()
            }
            .store(in: &bag)
        refreshMenu()
        if !prefs.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.openOnboarding()
            }
        }
    }

    var currentScheme: ColorScheme {
        if theme == "light" { return .light }
        if theme == "dark" { return .dark }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }

    func makeGlass(_ vc: NSViewController, size: NSSize) -> NSPanel {
        vc.view.wantsLayer = true
        vc.view.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        vc.view.layer?.cornerRadius = 10
        vc.view.layer?.cornerCurve = .continuous
        vc.view.layer?.masksToBounds = true
        applyStroke(to: vc.view)
        let p = DropPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = NSColor.black.withAlphaComponent(1.0 / 255.0)
        p.hasShadow = true
        p.level = .statusBar
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.acceptsMouseMovedEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentViewController = vc
        return p
    }

    func applyStroke(to view: NSView? = nil) {
        let px = 1.0 / (NSScreen.main?.backingScaleFactor ?? 2)
        let cg = prefs.strokeNS.cgColor
        let views: [NSView] = view.map { [$0] } ?? [host?.view, detailHost?.view].compactMap { $0 }
        for v in views {
            v.wantsLayer = true
            v.layer?.borderWidth = px
            v.layer?.borderColor = cg
        }
    }

    func refreshMenu() {
        guard extra != nil, let button = item?.button else { return }
        let chips = menuChips()
        extra.chips = chips
        extra.catAnimated = prefs.animations
        armCatAnim()
        let h = max(button.bounds.height, 22)
        let w = extra.fittingWidth
        if abs(extra.frame.width - w) > 0.5 || abs(extra.frame.height - h) > 0.5 {
            extra.frame = NSRect(origin: .zero, size: NSSize(width: w, height: h))
        }
        let len = w
        if abs(item.length - len) > 0.5 {
            item.length = len
        }
        let catF = extra.catFrame
        if chips != lastChips || (prefs.bar.contains("cat") && catF != lastCatFrame) || button.image == nil || extra.flashAlpha > 0 {
            lastChips = chips
            lastCatFrame = catF
            button.effectiveAppearance.performAsCurrentDrawingAppearance {
                button.image = extra.makeImage()
            }
        }
        if dropOpen { holdHighlight() } else {
            button.isHighlighted = false
            button.highlight(false)
        }
        if dropOpen {
            if !killedIds.isEmpty {
                let live = Set(sampler.snap.memProcesses.map(\.id))
                killedIds = killedIds.filter { live.contains($0) }
            }
            if prefs.dropLayout == "v2" {
                let key = v2ShapeKey()
                if key != lastV2ShapeKey {
                    lastV2ShapeKey = key
                    scheduleSizePopover()
                }
            } else {
                scheduleSizePopover()
            }
        }
    }

    func armCatAnim() {
        let on = prefs.bar.contains("cat") && prefs.animations
        if on {
            guard catTimer == nil else { return }
            scheduleCatTick()
        } else {
            catTimer?.invalidate()
            catTimer = nil
            extra.catTick = 0
        }
    }

    func scheduleCatTick() {
        catTimer?.invalidate()
        let step = CatAnim.ticksUntilChange(from: extra.catTick)
        let delay = CatAnim.tickInterval * Double(step)
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.tickCat(step: step)
        }
        t.tolerance = min(0.05, delay * 0.15)
        RunLoop.main.add(t, forMode: .common)
        catTimer = t
    }

    func tickCat(step: Int) {
        catTimer = nil
        guard prefs.bar.contains("cat"), prefs.animations else { return }
        extra.catTick = (extra.catTick + step) % CatAnim.cycleLength
        // Redraw only when the pose changes; the image is otherwise identical (and costly to rasterize).
        if let button = item?.button, extra.catFrame != lastCatFrame {
            lastCatFrame = extra.catFrame
            button.effectiveAppearance.performAsCurrentDrawingAppearance {
                button.image = extra.makeImage()
            }
            if dropOpen { holdHighlight() }
        }
        scheduleCatTick()
    }

    func holdHighlight() {
        guard dropOpen, let button = item.button else { return }
        button.isHighlighted = true
        button.highlight(true)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dropOpen, let b = self.item.button else { return }
            b.isHighlighted = true
            b.highlight(true)
        }
    }

    func releaseFans(sync: Bool = false) {
        fanGen &+= 1
        fanHold?.invalidate()
        fanHold = nil
        fanMode = .auto
        fanCtlError = nil
        sampler.trackTemps = false
        fanTargets = [:]
        fanReassertInFlight = false
        let work = {
            _ = sino_fan_ctl_auto()
            sino_fan_ctl_close()
        }
        if sync {
            fanQueue.sync(execute: work)
        } else {
            fanQueue.async(execute: work)
        }
    }

    /// Undoes both system changes behind one admin prompt. Uses the bundled helper: an older
    /// installed one doesn't know --uninstall and would start a second daemon.
    func removeSystemHelpers() {
        stopAwake(reason: "remove helpers")
        releaseFans()
        // runPrivileged escapes for AppleScript, so the path is quoted exactly as FanCtl.install() quotes it.
        let cmd = "/usr/bin/pmset -a disablesleep 0; rm -f \(PMSetHelper.sudoersFile) \(PMSetHelper.legacySudoersFile); \"\(FanCtl.bundledHelper)\" --uninstall"
        DispatchQueue.global(qos: .userInitiated).async {
            _ = PMSetHelper.runPrivileged(cmd)
        }
    }

    func setFanManual(_ on: Bool) {
        setFanMode(on ? .manual : .auto)
    }

    func setFanMode(_ mode: FanMode) {
        if fanCtlBusy { return }
        fanCtlError = nil
        if mode == .auto {
            releaseFans()
            return
        }
        fanGen &+= 1
        let gen = fanGen
        fanCtlBusy = true
        fanQueue.async { [weak self] in
            var ok = sino_fan_ctl_open() == 0 && sino_fan_ctl_version() >= SINO_HELPER_VERSION
            if !ok {
                sino_fan_ctl_close()
                ok = FanCtl.install() && sino_fan_ctl_open() == 0
                    && sino_fan_ctl_version() >= SINO_HELPER_VERSION
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.fanCtlBusy = false
                if self.fanGen == gen {
                    if ok {
                        self.armFans(mode)
                    } else {
                        self.fanCtlError = "Fan helper did not authorize or start."
                    }
                }
            }
        }
    }

    func installFanHelper() {
        guard !fanCtlBusy else { return }
        fanCtlError = nil
        fanCtlBusy = true
        fanQueue.async { [weak self] in
            sino_fan_ctl_close()
            let ok = FanCtl.install() && sino_fan_ctl_open() == 0
                && sino_fan_ctl_version() >= SINO_HELPER_VERSION
            DispatchQueue.main.async {
                guard let self else { return }
                self.fanCtlBusy = false
                if !ok {
                    self.fanCtlError = "Fan helper did not authorize or start."
                }
                self.objectWillChange.send()
            }
        }
    }

    func armFans(_ mode: FanMode) {
        fanMode = mode
        sampler.trackTemps = (mode == .curve)
        if mode == .manual {
            for f in sampler.snap.fans {
                let t = fanTargets[f.id] ?? f.rpm
                fanTargets[f.id] = t
            }
        }
        fanHold?.invalidate()
        fanHold = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.reassertFans()
        }
        reassertFans()
    }

    func setFanTarget(_ id: Int, _ rpm: Double) {
        guard fanMode == .manual else { return }
        fanTargets[id] = rpm
        fanQueue.async {
            _ = sino_fan_ctl_set(Int32(id), Float(rpm))
        }
    }

    func hottestTemp() -> Double {
        sampler.snap.temps.map(\.c).max() ?? 0
    }

    func curveTarget() -> Double {
        FanCurves.rpm(hottestTemp(), prefs.fanCurve)
    }

    func reassertFans() {
        guard !fanReassertInFlight else { return }
        let pairs: [(Int, Double)]
        switch fanMode {
        case .auto: return
        case .manual:
            pairs = fanTargets.map { ($0.key, $0.value) }
        case .curve:
            let rpm = curveTarget()
            pairs = sampler.snap.fans.map { f in
                fanTargets[f.id] = rpm
                return (f.id, rpm)
            }
        }
        guard !pairs.isEmpty else { return }
        fanReassertInFlight = true
        fanQueue.async { [weak self] in
            for (id, rpm) in pairs {
                if sino_fan_ctl_set(Int32(id), Float(rpm)) != 0 { break }
            }
            DispatchQueue.main.async {
                self?.fanReassertInFlight = false
            }
        }
    }

    func menuChips() -> [MenuChip] {
        let s = sampler.snap
        func chip(_ id: String) -> MenuChip? {
            switch id {
            case "ram": return MenuChip(label: "MEM", value: pct(s.ramPressure))
            case "cpu": return MenuChip(label: "CPU", value: pct(s.cpuUser + s.cpuSystem))
            case "gpu": return MenuChip(label: "GPU", value: pct(s.gpuUsage))
            case "storage": return MenuChip(label: "SSD", value: pct(s.diskUsedPct))
            case "net": return MenuChip(label: "↑ \(rate(s.netOut))", value: "↓ \(rate(s.netIn))", isNet: true)
            case "fans":
                guard let f = s.fans.first else { return nil }
                return MenuChip(label: "FAN", value: "\(Int(f.rpm))")
            case "battery":
                let n = Int((min(1, max(0, s.battCharge)) * 100).rounded())
                return MenuChip(label: "BAT", value: "\(n)", batteryFrac: s.battCharge, charging: s.charging)
            case "cat":
                return MenuChip(label: "CAT", value: "", isCat: true)
            default: return nil
            }
        }
        var out: [MenuChip] = []
        for id in prefs.barOrder where prefs.bar.contains(id) {
            if let c = chip(id) { out.append(c) }
        }
        if out.isEmpty {
            out.append(MenuChip(label: "MEM", value: pct(s.ramPressure)))
            out.append(MenuChip(label: "CPU", value: pct(s.cpuUser + s.cpuSystem)))
        }
        return out
    }

    func v2ShapeKey() -> String {
        let s = sampler.snap
        let vpn = VpnManager.shared
        return [
            "\(s.fans.count)",
            s.temps.isEmpty ? "0" : "1",
            "\(min(s.volumes.count, 3))",
            s.netTopName == "—" ? "0" : "1",
            s.ramSwapTotal > 0 ? "1" : "0",
            "\(min(s.energyProcesses.count, 3))",
            (s.systemLoadW > 0 || s.adapterPowerW > 0) ? "1" : "0",
            (s.charging && s.batteryPowerW > 0) ? "1" : "0",
            s.wifi ? "1" : "0",
            s.netGeo.location == "—" ? "0" : "1",
            vpn.enabled ? "1" : "0",
            "\(min(vpn.nodes.count, 5))",
            vpn.binaryReady ? "1" : "0",
            (vpn.lastError?.isEmpty == false) ? "1" : "0",
            Updater.shared.availableVersion ?? "",
            "\(prefs.cpuProcCount)",
            "\(prefs.ramProcCount)",
            fanMode.rawValue
        ].joined(separator: "|")
    }

    func scheduleSizePopover() {
        guard !sizeScheduled else { return }
        sizeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sizeScheduled = false
            guard self.dropOpen else { return }
            self.sizePopover()
        }
    }

    func sizePopover() {
        guard host != nil, drop != nil else { return }
        host.view.layoutSubtreeIfNeeded()
        var h = host.view.fittingSize.height
        if h < 80 { h = 120 }
        h = min(h, 780)
        let isV2 = prefs.dropLayout == "v2"
        if isV2 { lastV2ShapeKey = v2ShapeKey() }
        let w: CGFloat = isV2 ? Dashboard.v2Width : 268
        positionDrop(NSSize(width: w, height: h))
        for c in catchers { drop.order(.above, relativeTo: c.windowNumber) }
        if !isV2 {
            refreshCardFrames(host.view)
            if dropOpen { pickHover() }
            if panel != nil { showDetail() } else { hideDetail() }
        } else {
            hideDetail()
        }
    }

    func positionDrop(_ size: NSSize) {
        guard let button = item.button, let bwin = button.window else {
            drop.setContentSize(size)
            return
        }
        let br = bwin.convertToScreen(button.convert(button.bounds, to: nil))
        var x = br.midX - size.width / 2
        var y = br.minY - size.height - 5
        if let vis = (bwin.screen ?? NSScreen.main)?.visibleFrame {
            x = min(max(x, vis.minX + 6), vis.maxX - size.width - 6)
            if y < vis.minY { y = br.maxY + 5 }
        }
        let next = NSRect(x: x, y: y, width: size.width, height: size.height)
        let f = drop.frame
        if abs(f.minX - next.minX) > 0.5 || abs(f.minY - next.minY) > 0.5
            || abs(f.width - next.width) > 1 || abs(f.height - next.height) > 2 {
            drop.setFrame(next, display: true)
        }
    }

    func showDetail() {
        guard prefs.dropLayout != "v2", drop.isVisible, let panel, detail != nil else { return }
        if !detailBuilt {
            detailBuilt = true
            detailHost.rootView = AnyView(Dashboard(app: self, mode: .detail))
        }
        host.view.layoutSubtreeIfNeeded()
        refreshCardFrames(host.view)
        detailHost.view.layoutSubtreeIfNeeded()
        var h = detailHost.view.fittingSize.height
        if h < 80 { h = 120 }
        h = min(h, 780)
        let w: CGFloat = 268
        let gap: CGFloat = 6
        var x = drop.frame.minX - w - gap
        let top = cardFrames[panel]?.maxY ?? drop.frame.maxY
        var y = top - h
        if let vis = (drop.screen ?? NSScreen.main)?.visibleFrame {
            if x < vis.minX + 6 {
                x = drop.frame.maxX + gap
            }
            x = min(max(x, vis.minX + 6), vis.maxX - w - 6)
            y = min(max(y, vis.minY + 6), vis.maxY - h - 6)
        }
        let next = NSRect(x: x, y: y, width: w, height: h)
        let f = detail.frame
        if abs(f.minX - next.minX) > 0.5 || abs(f.minY - next.minY) > 0.5
            || abs(f.width - next.width) > 1 || abs(f.height - next.height) > 2 {
            detail.setFrame(next, display: true)
        }
        if !detail.isVisible { detail.orderFrontRegardless() }
        for c in catchers { detail.order(.above, relativeTo: c.windowNumber) }
        armTrack(detail)
    }

    func refreshCardFrames(_ v: NSView) {
        if let p = v as? FrameProbe { p.save() }
        v.subviews.forEach(refreshCardFrames)
    }

    func hideDetail() {
        detail?.orderOut(nil)
    }

    func setTheme(_ t: String) {
        prefs.writeSlot(currentScheme == .dark)
        theme = t
        UserDefaults.standard.set(t, forKey: "theme")
        lastDark = currentScheme == .dark
        prefs.loadSlot(lastDark)
        applyTheme()
        applyStroke()
        lastChips = []
        refreshMenu()
    }

    func cycleInterval() {
        let steps: [Double] = [0.5, 1, 2, 5]
        let i = steps.firstIndex { abs($0 - prefs.interval) < 0.05 } ?? 1
        prefs.setInterval(steps[(i + 1) % steps.count])
    }

    func cycleTheme() {
        let next = ["system", "light", "dark"].drop(while: { $0 != theme }).dropFirst().first ?? "system"
        setTheme(next)
    }
}
