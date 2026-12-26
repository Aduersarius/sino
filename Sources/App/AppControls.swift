import AppKit
import Carbon
import Darwin
import IOKit.pwr_mgt
import SwiftUI

extension App {
    /// Returns true when the click was consumed. A right-click that arrives with the lid shut is
    /// hardware noise: the menu bar is not reachable through a closed panel, and acting on it
    /// ended the Awake session and cleared lid-sleep prevention.
    @discardableResult
    func handleAwakeRightClick() -> Bool {
        // The feature switch comes first: with right-click toggle disabled the event keeps its
        // normal path, lid shut or not.
        guard prefs.rightClickAwake else { return false }
        if LidFold.shared.isLidShut {
            foldLog("right-click ignored: the lid is shut")
            return true
        }
        toggleAwakeWithFlash(source: "right-click")
        return true
    }

    func toggleAwakeWithFlash(source: String = "flash") {
        toggleAwake(source: source)
        flashMenuBarItem(active: isAwakeActive)
    }

    func flashMenuBarItem(active: Bool) {
        flashTimer?.invalidate()
        flashTimer = nil
        let color = active
            ? NSColor(srgbRed: 0.20, green: 0.82, blue: 0.38, alpha: 1.0) // ON: Green
            : NSColor(srgbRed: 1.00, green: 0.32, blue: 0.30, alpha: 1.0) // OFF: Red
        extra?.flashColor = color
        extra?.flashAlpha = 1.0

        if let button = item?.button {
            button.effectiveAppearance.performAsCurrentDrawingAppearance {
                button.image = extra?.makeImage()
            }
        }

        let startTime = Date()
        let duration: TimeInterval = 0.35
        if let button = item?.button {
            button.isHighlighted = true
            button.highlight(true)
        }
        flashTimer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] timer in
            guard let self, let extra = self.extra, let button = self.item?.button else {
                timer.invalidate()
                return
            }
            let elapsed = Date().timeIntervalSince(startTime)
            if elapsed >= duration {
                timer.invalidate()
                self.flashTimer = nil
                extra.flashAlpha = 0
                extra.flashColor = nil
                if !self.dropOpen {
                    button.isHighlighted = false
                    button.highlight(false)
                }
                button.effectiveAppearance.performAsCurrentDrawingAppearance {
                    button.image = extra.makeImage()
                }
            } else {
                extra.flashAlpha = CGFloat(1.0 - (elapsed / duration))
                button.effectiveAppearance.performAsCurrentDrawingAppearance {
                    button.image = extra.makeImage()
                }
            }
        }
        if let flashTimer {
            RunLoop.main.add(flashTimer, forMode: .common)
        }
    }
    func toggleAwake(duration: TimeInterval? = nil, source: String = "unknown") {
        foldLog("toggleAwake from \(source)")
        if isAwakeActive {
            stopAwake(reason: "toggle")
        } else {
            startAwake(duration: duration)
        }
    }

    var preventDisplaySleep: Bool {
        get { prefs.preventDisplaySleep }
        set { setPreventDisplaySleep(newValue) }
    }

    var preventLidSleep: Bool {
        get { prefs.preventLidSleep }
        set { setPreventLidSleep(newValue) }
    }

    func startAwake(duration: TimeInterval? = nil) {
        stopAwake(resetPMSet: false)
        let type = prefs.preventDisplaySleep ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        var id: IOPMAssertionID = 0
        let ret = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Sino Awake" as CFString,
            &id
        )
        if ret == kIOReturnSuccess {
            awakeAssertionID = id
            isAwakeActive = true
            prefs.setAwakeActive(true)
            prefs.setAwakeUntil(duration.map { Date().timeIntervalSince1970 + $0 } ?? 0)
            if prefs.preventLidSleep {
                PMSetHelper.setSleepDisabled(true) { [weak self] ok in
                    if !ok { self?.prefs.setPreventLidSleep(false) }
                }
            }
            syncLidFold()
            if let duration, duration > 0 {
                awakeRemainingSeconds = Int(duration)
                awakeTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    if let rem = self.awakeRemainingSeconds, rem > 1 {
                        self.awakeRemainingSeconds = rem - 1
                    } else {
                        self.stopAwake(reason: "duration expired")
                    }
                }
            } else {
                awakeRemainingSeconds = nil
            }
        }
    }

    /// The lid fold only runs while Awake is holding the system open with the lid closed.
    func refreshLidFeatures() { syncLidFold() }

    func syncLidFold() {
        // Awake is the mode that keeps the Mac running with the lid shut. With it off, closing the
        // lid sleeps the Mac as macOS intends, so the sensor stays idle too.
        foldLog("syncLidFold: awake \(isAwakeActive), preventLidSleep \(prefs.preventLidSleep)")
        if isAwakeActive {
            LidFold.shared.start()
        } else {
            LidFold.shared.stop()
        }
    }

    func stopAwake(resetPMSet: Bool = true, sync: Bool = false, keepPersisted: Bool = false,
                   reason: String = "explicit", forceReset: Bool = false) {
        foldLog("stopAwake: \(reason), resetPMSet \(resetPMSet), keepPersisted \(keepPersisted)")
        if !keepPersisted { prefs.setAwakeActive(false) }
        awakeTimer?.invalidate()
        awakeTimer = nil
        awakeRemainingSeconds = nil
        if awakeAssertionID != 0 {
            IOPMAssertionRelease(awakeAssertionID)
            awakeAssertionID = 0
        }
        // On quit the state read is not evidence: an enable may still be queued behind this call.
        // A forced reset always writes, and the serial queue makes it the last write.
        if resetPMSet {
            // Unconditional: the state read races a queued enable, so a skipped write here is
            // exactly how prevention used to survive the session that owned it.
            if sync {
                PMSetHelper.setSleepDisabledNow(false)
            } else {
                PMSetHelper.setSleepDisabled(false)
            }
        }
        isAwakeActive = false
        syncLidFold()
    }

    func setPreventDisplaySleep(_ prevent: Bool) {
        prefs.setPreventDisplaySleep(prevent)
        if isAwakeActive {
            let dur: TimeInterval? = awakeRemainingSeconds.map { TimeInterval($0) }
            startAwake(duration: dur)
        }
    }

    func setPreventLidSleep(_ prevent: Bool) {
        prefs.setPreventLidSleep(prevent)
        syncLidFold()
        guard isAwakeActive else { return }
        PMSetHelper.setSleepDisabled(prevent) { [weak self] ok in
            if prevent, !ok { self?.prefs.setPreventLidSleep(false) }
        }
    }

    func openUtil(_ name: String) {
        let paths = [
            "/System/Applications/Utilities/\(name).app",
            "/System/Applications/\(name).app",
            "/Applications/Utilities/\(name).app"
        ]
        for p in paths where FileManager.default.fileExists(atPath: p) {
            NSWorkspace.shared.open(URL(fileURLWithPath: p))
            return
        }
    }

    func openCustomApp(slot: Int = 1) {
        let path = prefs.customAppPath(slot: slot)
        if path.isEmpty || !FileManager.default.fileExists(atPath: path) {
            hideDrop()
            DispatchQueue.main.async { self.prefs.pickCustomApp(slot: slot) }
            return
        }
        hideDrop()
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func applyTheme() {
        switch theme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    func selectSettingsPage(_ page: String) {
        settingsPage = page
    }

    func pinHudAboveSettings(_ on: Bool) {
        let lv: NSWindow.Level = on ? .popUpMenu : .statusBar
        drop?.level = lv
        detail?.level = lv
        if on {
            settingsWC?.window?.level = .statusBar
            onboardingWC?.window?.level = .statusBar
            restackChrome()
        } else {
            settingsWC?.window?.level = .normal
            onboardingWC?.window?.level = .normal
        }
    }

    func restackChrome() {
        guard drop != nil else { return }
        for c in catchers {
            c.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            drop.order(.above, relativeTo: c.windowNumber)
            if detail.isVisible { detail.order(.above, relativeTo: c.windowNumber) }
        }
        if let sw = settingsWC?.window, sw.isVisible {
            drop.order(.above, relativeTo: sw.windowNumber)
            if detail.isVisible { detail.order(.above, relativeTo: sw.windowNumber) }
        }
        if let ow = onboardingWC?.window, ow.isVisible {
            drop.order(.above, relativeTo: ow.windowNumber)
            if detail.isVisible { detail.order(.above, relativeTo: ow.windowNumber) }
        }
    }

    func setPanel(_ v: Panel?) {
        hidePanel?.cancel()
        hidePanel = nil
        if let v {
            let changed = panel != v
            panel = v
            if changed || detail?.isVisible != true {
                showDetail()
            }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.panel != nil else { return }
            self.panel = nil
            self.hideDetail()
        }
        hidePanel = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func snapKill(_ p: ProcSample) {
        confirmingKillPid = nil
        activeKillButton = nil
        vanish[p.id] = Date()
        vanishGhosts[p.id] = p
        killedIds.insert(p.id)
        quitPids(p.pids.isEmpty ? [p.id] : p.pids)
        let id = p.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                self?.vanish.removeValue(forKey: id)
                self?.vanishGhosts.removeValue(forKey: id)
            }
        }
    }

    func quitPids(_ pids: [pid_t]) {
        for pid in pids {
            guard pid > 1, pid != getpid() else { continue }
            if let running = NSRunningApplication(processIdentifier: pid) {
                if !running.terminate() { running.forceTerminate() }
            } else {
                kill(pid, SIGTERM)
            }
        }
    }

    func refreshLowPowerMode() {
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Explicit setter for the lid-close rule; same guard and background call as the toggle.
    func setLowPowerMode(_ on: Bool) {
        guard !lpmBusy, lowPowerMode != on else { return }
        lpmBusy = true
        lowPowerMode = on
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = PMSetHelper.setLowPowerMode(on)
            let actual = ok ? PMSetHelper.readLowPowerMode() : ProcessInfo.processInfo.isLowPowerModeEnabled
            DispatchQueue.main.async {
                self?.lpmBusy = false
                self?.lowPowerMode = actual
            }
        }
    }

    func toggleLowPowerMode() {
        guard !lpmBusy else { return }
        lpmBusy = true
        let next = !lowPowerMode
        lowPowerMode = next
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = PMSetHelper.setLowPowerMode(next)
            let actual = ok ? PMSetHelper.readLowPowerMode() : ProcessInfo.processInfo.isLowPowerModeEnabled
            DispatchQueue.main.async {
                self?.lpmBusy = false
                self?.lowPowerMode = actual
            }
        }
    }

    // ponytail: first orderFront of a never-shown transparent NSPanel has no WindowServer hit mask.
    // User's first open must be the second orderFront. Off-screen + alpha 0 so it doesn't flash.
    func primeHUD(_ p: NSPanel) {
        p.alphaValue = 0
        p.setFrame(NSRect(x: -8000, y: -8000, width: 268, height: 400), display: true)
        p.orderFrontRegardless()
        p.displayIfNeeded()
        p.orderOut(nil)
        p.alphaValue = 1
    }

    func hudAtPointer() -> NSPanel? {
        let loc = NSEvent.mouseLocation
        if drop.frame.contains(loc) { return drop }
        if detail.isVisible, detail.frame.contains(loc) { return detail }
        return nil
    }

    func forwardClick(_ e: NSEvent, to w: NSPanel) {
        guard !forwardingClick else { return }
        forwardingClick = true
        defer { forwardingClick = false }
        let pt = w.convertPoint(fromScreen: NSEvent.mouseLocation)
        guard let ev = NSEvent.mouseEvent(
            with: e.type,
            location: pt,
            modifierFlags: e.modifierFlags,
            timestamp: e.timestamp,
            windowNumber: w.windowNumber,
            context: nil,
            eventNumber: e.eventNumber,
            clickCount: e.clickCount,
            pressure: 1
        ) else { return }
        w.sendEvent(ev)
    }

    func showDrop() {
        guard !dropOpen else { return }
        cardFrames.removeAll()
        lastV2ShapeKey = ""
        sizeScheduled = false
        ignoreClicksUntil = Date().addingTimeInterval(0.35)
        dropOpen = true
        refreshLowPowerMode()
        sampler.runHeavy()
        objectWillChange.send()
        host.rootView = AnyView(Dashboard(app: self, mode: .main))
        // First open: the hosting view has just swapped from Color.clear. Force its layout before
        // measuring, or the popover is sized from an empty tree and the toolbar row ends up below
        // the panel edge, where it cannot be hovered.
        host.view.needsLayout = true
        host.view.layoutSubtreeIfNeeded()
        refreshMenu()
        sizePopover()
        foldLog(String(format: "drop pass1 height %.1f fitting %.1f", drop.frame.height, host.view.fittingSize.height))
        drop.orderFrontRegardless()
        finishShow(clicks: true)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dropOpen else { return }
            self.host.view.layoutSubtreeIfNeeded()
            self.sizePopover()
            self.refreshCardFrames(self.host.view)
            self.restackChrome()
            foldLog(String(format: "drop pass2 height %.1f fitting %.1f", self.drop.frame.height, self.host.view.fittingSize.height))
            // The first open builds the SwiftUI tree from scratch; one more pass a frame later
            // settles the height before the pointer can reach the bottom row.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self, self.dropOpen else { return }
                self.host.view.layoutSubtreeIfNeeded()
                self.sizePopover()
                self.refreshCardFrames(self.host.view)
                armTrack(self.drop)
                foldLog(String(format: "drop pass3 height %.1f fitting %.1f", self.drop.frame.height, self.host.view.fittingSize.height))
            }
        }
    }

    func finishShow(clicks: Bool) {
        host.view.layoutSubtreeIfNeeded()
        sizePopover()
        refreshCardFrames(host.view)
        if clicks { startClickMon() }
        if settingsWC?.window?.isVisible == true || onboardingWC?.window?.isVisible == true {
            pinHudAboveSettings(true)
        }
    }

    @objc func toggle() {
        if dropOpen {
            hideDrop()
        } else {
            showDrop()
        }
    }

    func hideDrop() {
        guard drop != nil else { return }
        pinHudAboveSettings(false)
        TooltipManager.shared.hideImmediately()
        hideDetail()
        cardFrames.removeAll()
        lastV2ShapeKey = ""
        sizeScheduled = false
        procQuery = ""
        procSearchFocused = false
        vanish.removeAll()
        vanishGhosts.removeAll()
        killedIds.removeAll()
        procFieldHost.field.removeFromSuperview()
        if let p = drop as? DropPanel {
            p.allowKey = false
            p.becomesKeyOnlyIfNeeded = true
        }
        if let p = detail as? DropPanel { p.allowKey = false }
        drop.orderOut(nil)
        panel = nil
        dropOpen = false
        // An alive SwiftUI tree re-renders every display cycle even while ordered out.
        host.rootView = AnyView(Color.clear)
        detailHost.rootView = AnyView(Color.clear)
        detailBuilt = false
        sampler.stopHeavy()
        item.button?.isHighlighted = false
        item.button?.highlight(false)
        stopClickMon()
    }

    func focusProcSearch(from pad: NSView) {
        guard dropOpen, let win = pad.window ?? detail else { return }
        procSearchFocused = true
        if let p = win as? DropPanel {
            p.allowKey = true
            p.becomesKeyOnlyIfNeeded = false
        }
        win.makeKey()
        let f = procFieldHost.field
        f.stringValue = procQuery
        f.textColor = .clear
        f.backgroundColor = .clear
        f.alphaValue = 0
        guard let cv = win.contentView else { return }
        f.frame = pad.convert(pad.bounds, to: cv)
        if f.superview !== cv { cv.addSubview(f) }
        win.makeFirstResponder(f)
        if let tv = f.currentEditor() as? NSTextView {
            tv.insertionPointColor = .clear
        }
    }

    func blurProcSearch() {
        procQuery = ""
        procSearchFocused = false
        procFieldHost.field.removeFromSuperview()
        if let p = drop as? DropPanel { p.allowKey = false }
        if let p = detail as? DropPanel { p.allowKey = false }
    }

    func startClickMon() {
        stopClickMon()
        clickMon = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.closeIfOutside()
        }
        let screens = NSScreen.screens.isEmpty ? [(item.button?.window?.screen ?? NSScreen.main)].compactMap { $0 } : NSScreen.screens
        catchers = screens.map { s in
            let p = NSPanel(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = NSColor.black.withAlphaComponent(1.0 / 255.0)
            p.hasShadow = false
            p.ignoresMouseEvents = false
            p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            let v = CatcherView(frame: NSRect(origin: .zero, size: s.frame.size))
            v.autoresizingMask = [.width, .height]
            v.onDown = { [weak self] in
                guard let self else { return }
                let loc = NSEvent.mouseLocation
                if self.drop.frame.contains(loc) { return }
                if self.detail.isVisible, self.detail.frame.contains(loc) { return }
                self.closeIfOutside()
            }
            p.contentView = v
            p.setFrame(s.frame, display: false)
            p.orderFrontRegardless()
            return p
        }
        for c in catchers {
            c.order(.below, relativeTo: drop.windowNumber)
            if detail.isVisible { c.order(.below, relativeTo: detail.windowNumber) }
        }
        restackChrome()
        startHoverMon()
        dropClickMon = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp]) { [weak self] e in
            guard let self else { return e }
            if self.forwardingClick { return e }
            if let w = self.hudAtPointer(), e.window !== w {
                self.forwardClick(e, to: w)
                return nil
            }
            if self.confirmingKillPid != nil {
                if let btn = self.activeKillButton, let win = btn.window, e.window == win {
                    let hit = win.contentView?.hitTest(e.locationInWindow)
                    let loc = btn.convert(e.locationInWindow, from: nil)
                    let onBtn = (hit === btn) || (hit?.isDescendant(of: btn) == true) || btn.bounds.insetBy(dx: -4, dy: -4).contains(loc)
                    if !onBtn {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                            self.confirmingKillPid = nil
                            self.activeKillButton = nil
                        }
                    }
                } else if e.window !== self.drop && e.window !== self.detail {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        self.confirmingKillPid = nil
                        self.activeKillButton = nil
                    }
                }
            }
            if e.window !== self.drop, e.window !== self.detail {
                self.closeIfOutside()
            }
            return e
        }
    }

    func startHoverMon() {
        stopHoverMon()
        armTrack(drop)
        armTrack(detail)
        hoverMon = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] e in
            self?.pickHover()
            return e
        }
        pickHover()
    }

    func armTrack(_ w: NSWindow?) {
        guard let v = w?.contentView else { return }
        v.trackingAreas.filter { $0.owner === self }.forEach(v.removeTrackingArea)
        v.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { pickHover() }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) { pickHover() }
    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) { pickHover() }

    func stopHoverMon() {
        if let hoverMon { NSEvent.removeMonitor(hoverMon) }
        hoverMon = nil
        for w in [drop, detail] as [NSWindow?] {
            guard let v = w?.contentView else { continue }
            v.trackingAreas.filter { $0.owner === self }.forEach(v.removeTrackingArea)
        }
    }

    func pickHover() {
        guard dropOpen else { return }
        if prefs.dropLayout == "v2" {
            if panel != nil { setPanel(nil) }
            return
        }
        let loc = NSEvent.mouseLocation
        // Gap between main plate and detail is 6pt — keep the side panel alive while crossing it.
        if detail.isVisible, detail.frame.insetBy(dx: -8, dy: -8).contains(loc) {
            if let panel { setPanel(panel) }
            return
        }
        for idStr in prefs.dropOrder {
            guard prefs.drop.contains(idStr), let p = Panel(rawValue: idStr) else { continue }
            if let frame = cardFrames[p], frame.contains(loc), drop.frame.intersects(frame) {
                setPanel(p)
                return
            }
        }
        setPanel(nil)
    }

    func stopClickMon() {
        if let clickMon { NSEvent.removeMonitor(clickMon) }
        clickMon = nil
        if let dropClickMon { NSEvent.removeMonitor(dropClickMon) }
        dropClickMon = nil
        stopHoverMon()
        catchers.forEach { $0.orderOut(nil) }
        catchers.removeAll()
    }

    func closeIfOutside() {
        guard dropOpen else { return }
        if Date() < ignoreClicksUntil { return }
        let loc = NSEvent.mouseLocation
        if drop.frame.contains(loc) { return }
        if detail.isVisible, detail.frame.contains(loc) { return }
        if let button = item.button, let w = button.window {
            let br = w.convertToScreen(button.convert(button.bounds, to: nil))
            if br.contains(loc) { return }
        }
        if let sw = settingsWC?.window, sw.isVisible, sw.frame.contains(loc) { return }
        if let ow = onboardingWC?.window, ow.isVisible, ow.frame.contains(loc) { return }
        hideDrop()
    }

final class SettingsWindow: NSWindow {
    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        adjustButtons()
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool) {
        super.setFrame(frameRect, display: displayFlag)
        adjustButtons()
    }

    func adjustButtons() {
        guard let close = standardWindowButton(.closeButton),
              let minB = standardWindowButton(.miniaturizeButton),
              let zoom = standardWindowButton(.zoomButton) else { return }
        let cx: CGFloat = 20
        let y: CGFloat = 4
        if abs(close.frame.origin.x - cx) > 0.5 || abs(close.frame.origin.y - y) > 0.5 {
            close.frame.origin = NSPoint(x: cx, y: y)
        }
        let mx = close.frame.maxX + 6
        if abs(minB.frame.origin.x - mx) > 0.5 || abs(minB.frame.origin.y - y) > 0.5 {
            minB.frame.origin = NSPoint(x: mx, y: y)
        }
        let zx = minB.frame.maxX + 6
        if abs(zoom.frame.origin.x - zx) > 0.5 || abs(zoom.frame.origin.y - y) > 0.5 {
            zoom.frame.origin = NSPoint(x: zx, y: y)
        }
        if zoom.isEnabled { zoom.isEnabled = false }
    }
}

    func openSettings(page: String? = nil) {
        if let page { settingsPage = page }
        hideDrop()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if settingsWC == nil {
            let vc = NSHostingController(rootView: SettingsRoot(app: self, prefs: prefs, sampler: sampler))
            let w = SettingsWindow(contentViewController: vc)
            w.title = "Sino"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.acceptsMouseMovedEvents = true
            w.isMovableByWindowBackground = true
            w.backgroundColor = .windowBackgroundColor
            w.minSize = NSSize(width: 640, height: 520)
            w.maxSize = NSSize(width: 640, height: 1200)
            w.setContentSize(NSSize(width: 640, height: 680))
            w.center()
            settingsWC = NSWindowController(window: w)
            if let obs = settingsCloseObs { NotificationCenter.default.removeObserver(obs) }
            settingsCloseObs = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                if let obs = self?.settingsCloseObs {
                    NotificationCenter.default.removeObserver(obs)
                    self?.settingsCloseObs = nil
                }
                self?.hideDrop()
                self?.settingsWC = nil
                if self?.onboardingWC == nil {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        settingsWC?.showWindow(nil)
        settingsWC?.window?.makeKeyAndOrderFront(nil)
        settingsWC?.window?.orderFrontRegardless()
    }

    func openOnboarding() {
        hideDrop()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if onboardingWC == nil {
            let vc = NSHostingController(rootView: OnboardingView(app: self, prefs: prefs))
            let w = NSWindow(contentViewController: vc)
            w.title = "Welcome to Sino"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.acceptsMouseMovedEvents = true
            w.setContentSize(NSSize(width: 480, height: 430))
            w.center()
            onboardingWC = NSWindowController(window: w)
            if let obs = onboardingCloseObs { NotificationCenter.default.removeObserver(obs) }
            onboardingCloseObs = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                if let obs = self?.onboardingCloseObs {
                    NotificationCenter.default.removeObserver(obs)
                    self?.onboardingCloseObs = nil
                }
                self?.prefs.setHasCompletedOnboarding(true)
                self?.onboardingWC = nil
                if self?.settingsWC == nil {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        onboardingWC?.showWindow(nil)
        onboardingWC?.window?.makeKeyAndOrderFront(nil)
        onboardingWC?.window?.orderFrontRegardless()
    }

    func closeOnboarding() {
        prefs.setHasCompletedOnboarding(true)
        if let obs = onboardingCloseObs {
            NotificationCenter.default.removeObserver(obs)
            onboardingCloseObs = nil
        }
        onboardingWC?.close()
        onboardingWC = nil
        if settingsWC == nil {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
