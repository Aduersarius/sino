import AppKit
import SwiftUI

struct CPULoadBar: NSViewRepresentable {
    var user: Double
    var system: Double
    var accent: NSColor
    var track: NSColor
    func makeNSView(context: Context) -> CPULoadView {
        let v = CPULoadView()
        v.user = user; v.system = system; v.accent = accent; v.track = track
        v.frost = Prefs.shared.frostMaterial
        v.stroke = Prefs.shared.strokeNS
        return v
    }
    func updateNSView(_ v: CPULoadView, context: Context) {
        v.user = user; v.system = system; v.accent = accent; v.track = track
        v.frost = Prefs.shared.frostMaterial
        v.stroke = Prefs.shared.strokeNS
        v.needsDisplay = true
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CPULoadView, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 200, height: 8)
    }
}

final class CPULoadView: NSView {
    var user = 0.0 {
        didSet {
            targetUser = user
            startAnimationIfNeeded()
        }
    }
    var system = 0.0 {
        didSet {
            targetSystem = system
            startAnimationIfNeeded()
        }
    }
    var accent = NSColor.systemBlue
    var track = NSColor.white.withAlphaComponent(0.12)
    var frost = NSVisualEffectView.Material.hudWindow
    var stroke = NSColor.labelColor.withAlphaComponent(0.22)

    private var curUser = 0.0
    private var curSystem = 0.0
    private var targetUser = 0.0
    private var targetSystem = 0.0
    private var animTimer: Timer?

    private func startAnimationIfNeeded() {
        if !Prefs.shared.animations {
            curUser = targetUser
            curSystem = targetSystem
            needsDisplay = true
            return
        }
        if animTimer != nil { return }
        if curUser == 0 && curSystem == 0 {
            curUser = targetUser
            curSystem = targetSystem
            needsDisplay = true
            return
        }
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            let du = (self.targetUser - self.curUser) * 0.45
            let ds = (self.targetSystem - self.curSystem) * 0.45
            self.curUser += du
            self.curSystem += ds
            if abs(self.targetUser - self.curUser) < 0.001 && abs(self.targetSystem - self.curSystem) < 0.001 {
                self.curUser = self.targetUser
                self.curSystem = self.targetSystem
                self.animTimer?.invalidate()
                self.animTimer = nil
            }
            self.needsDisplay = true
        }
        if let animTimer {
            RunLoop.main.add(animTimer, forMode: .common)
        }
    }
    private var hover = 0 { didSet { if oldValue != hover { needsDisplay = true; updateTip() } } }
    private var tip: NSPanel?
    private let tipFrost: NSVisualEffectView = {
        let v = NSVisualEffectView()
        v.state = .active
        v.blendingMode = .behindWindow
        v.wantsLayer = true
        v.layer?.cornerRadius = 8
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }()
    private let tipLab: NSTextField = {
        let t = NSTextField(labelWithString: "")
        t.font = .systemFont(ofSize: 12, weight: .regular)
        t.textColor = .secondaryLabelColor
        t.drawsBackground = false
        t.isBordered = false
        t.alignment = .center
        return t
    }()
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            trackingAreas.forEach(removeTrackingArea)
            hover = 0
            return
        }
        armTracking()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        armTracking()
    }
    private func armTracking() {
        if trackingAreas.contains(where: { $0.owner === self }) { return }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .assumeInside],
            owner: self,
            userInfo: nil
        ))
    }
    private func pointerInside() -> Bool {
        guard let w = window else { return false }
        let p = convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        return bounds.contains(p)
    }
    override func mouseMoved(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        hover = seg(at: x)
    }
    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        if pointerInside() { return }
        hover = 0
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { hideTip() }
        super.viewWillMove(toWindow: newWindow)
    }
    deinit { hideTip() }
    private func seg(at x: CGFloat) -> Int {
        let w = max(bounds.width, 1)
        let u = CGFloat(min(1, max(0, user))) * w
        let s = CGFloat(min(1, max(0, system))) * w
        if x < u { return 1 }
        if x < u + s { return 2 }
        return 3
    }
    private func hideTip() {
        if let p = tip {
            p.parent?.removeChildWindow(p)
            p.orderOut(nil)
        }
    }
    private func updateTip() {
        guard hover != 0, let win = window else { hideTip(); return }
        let u = Int((user * 100).rounded())
        let s = Int((system * 100).rounded())
        let i = max(0, 100 - u - s)
        let text: String
        switch hover {
        case 1: text = "User \(u)%"
        case 2: text = "System \(s)%"
        default: text = "Idle \(i)%"
        }
        tipLab.stringValue = text
        tipLab.sizeToFit()
        let padX: CGFloat = 10
        let padY: CGFloat = 5
        let sz = NSSize(width: tipLab.frame.width + padX * 2, height: tipLab.frame.height + padY * 2)
        tipLab.frame = NSRect(x: padX, y: padY, width: tipLab.frame.width, height: tipLab.frame.height)
        tipFrost.material = frost
        let px = 1 / (window?.backingScaleFactor ?? 2)
        tipFrost.layer?.borderWidth = px
        tipFrost.layer?.borderColor = stroke.cgColor
        if tip == nil {
            tipFrost.addSubview(tipLab)
            let p = NSPanel(
                contentRect: NSRect(origin: .zero, size: sz),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.contentView = tipFrost
            win.addChildWindow(p, ordered: .above)
            tip = p
        }
        tipFrost.frame = NSRect(origin: .zero, size: sz)
        tip?.setContentSize(sz)
        tip?.level = NSWindow.Level(rawValue: win.level.rawValue + 1)
        let uw = CGFloat(min(1, max(0, user))) * bounds.width
        let sw = CGFloat(min(1, max(0, system))) * bounds.width
        let mid: CGFloat
        switch hover {
        case 1: mid = uw / 2
        case 2: mid = uw + sw / 2
        default: mid = uw + sw + max(0, bounds.width - uw - sw) / 2
        }
        let top = NSPoint(x: mid, y: isFlipped ? 0 : bounds.height)
        let inWin = convert(top, to: nil)
        let scr = win.convertToScreen(NSRect(origin: inWin, size: .zero)).origin
        let x = scr.x - sz.width / 2
        let y = scr.y + 8
        tip?.setFrame(NSRect(x: x, y: y, width: sz.width, height: sz.height), display: true)
        tip?.orderFrontRegardless()
    }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        let rad = r.height / 2
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad).addClip()
        track.setFill(); r.fill()
        let u = CGFloat(min(1, max(0, curUser))) * r.width
        let s = CGFloat(min(1, max(0, curSystem))) * r.width
        accent.withAlphaComponent(0.45).setFill()
        NSRect(x: r.minX, y: r.minY, width: u + s, height: r.height).fill()
        accent.setFill()
        NSRect(x: r.minX, y: r.minY, width: u, height: r.height).fill()
        if hover != 0 {
            NSColor.white.withAlphaComponent(0.28).setFill()
            let x0: CGFloat
            let w: CGFloat
            switch hover {
            case 1: x0 = r.minX; w = u
            case 2: x0 = r.minX + u; w = s
            default: x0 = r.minX + u + s; w = r.width - u - s
            }
            NSRect(x: x0, y: r.minY, width: max(w, 0), height: r.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class SparklineNSView: NSView {
    var values: [Double] = [] {
        didSet {
            guard values != oldValue else { return }
            targetValues = values
            if currentValues.count != values.count {
                currentValues = values
                needsDisplay = true
            } else {
                startAnimationIfNeeded()
            }
        }
    }
    var color: NSColor = .systemBlue {
        didSet {
            guard !color.isEqual(oldValue) else { return }
            needsDisplay = true
        }
    }

    private var currentValues: [Double] = []
    private var targetValues: [Double] = []
    private var animTimer: Timer?

    override var isOpaque: Bool { false }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            animTimer?.invalidate()
            animTimer = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    deinit {
        animTimer?.invalidate()
    }

    private func startAnimationIfNeeded() {
        if !Prefs.shared.animations {
            currentValues = targetValues
            needsDisplay = true
            return
        }
        if animTimer != nil { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            var changed = false
            for i in 0..<self.currentValues.count {
                let diff = self.targetValues[i] - self.currentValues[i]
                if abs(diff) > 0.002 {
                    self.currentValues[i] += diff * 0.55
                    changed = true
                } else {
                    self.currentValues[i] = self.targetValues[i]
                }
            }
            if !changed {
                self.animTimer?.invalidate()
                self.animTimer = nil
            }
            self.needsDisplay = true
        }
        if let animTimer {
            RunLoop.main.add(animTimer, forMode: .common)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !currentValues.isEmpty else { return }
        let n = max(currentValues.count, 1)
        let w = bounds.width / CGFloat(n)
        let bw = max(1.2, w * 0.62)
        color.setFill()
        for (i, v) in currentValues.enumerated() {
            let h = max(1, CGFloat(min(1, max(0, v))) * bounds.height)
            let r = NSRect(x: CGFloat(i) * w, y: bounds.minY, width: bw, height: h)
            let path = NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1)
            path.fill()
        }
    }
}

struct Sparkline: NSViewRepresentable {
    let values: [Double]
    let color: Color

    func makeNSView(context: Context) -> SparklineNSView {
        let v = SparklineNSView()
        v.values = values
        v.color = NSColor(color)
        return v
    }

    func updateNSView(_ nsView: SparklineNSView, context: Context) {
        nsView.values = values
        nsView.color = NSColor(color)
    }
}

final class NetChartNSView: NSView {
    var up: [Double] = [] {
        didSet {
            guard up != oldValue else { return }
            targetUp = up
            if curUp.count != up.count { curUp = up; needsDisplay = true }
            else { startAnimationIfNeeded() }
        }
    }
    var down: [Double] = [] {
        didSet {
            guard down != oldValue else { return }
            targetDown = down
            if curDown.count != down.count { curDown = down; needsDisplay = true }
            else { startAnimationIfNeeded() }
        }
    }

    private var curUp: [Double] = []
    private var curDown: [Double] = []
    private var targetUp: [Double] = []
    private var targetDown: [Double] = []
    private var animTimer: Timer?

    private static let upNSCol = NSColor(srgbRed: 1.0, green: 0.38, blue: 0.38, alpha: 1.0)
    private static let downNSCol = NSColor(srgbRed: 0.35, green: 0.80, blue: 0.95, alpha: 1.0)

    override var isOpaque: Bool { false }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            animTimer?.invalidate()
            animTimer = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    deinit {
        animTimer?.invalidate()
    }

    private func startAnimationIfNeeded() {
        if !Prefs.shared.animations {
            curUp = targetUp
            curDown = targetDown
            needsDisplay = true
            return
        }
        if animTimer != nil { return }
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            var changed = false
            for i in 0..<self.curUp.count {
                let diff = self.targetUp[i] - self.curUp[i]
                if abs(diff) > max(0.002, abs(self.targetUp[i]) * 0.002) {
                    self.curUp[i] += diff * 0.55
                    changed = true
                } else {
                    self.curUp[i] = self.targetUp[i]
                }
            }
            for i in 0..<self.curDown.count {
                let diff = self.targetDown[i] - self.curDown[i]
                if abs(diff) > max(0.002, abs(self.targetDown[i]) * 0.002) {
                    self.curDown[i] += diff * 0.55
                    changed = true
                } else {
                    self.curDown[i] = self.targetDown[i]
                }
            }
            if !changed {
                self.animTimer?.invalidate()
                self.animTimer = nil
            }
            self.needsDisplay = true
        }
        if let animTimer {
            RunLoop.main.add(animTimer, forMode: .common)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let n = max(curUp.count, max(curDown.count, 1))
        let w = bounds.width / CGFloat(n)
        let bw = max(1.2, w * 0.62)
        var peak = 1.0
        for i in 0..<n {
            if i < curUp.count { peak = max(peak, curUp[i]) }
            if i < curDown.count { peak = max(peak, curDown[i]) }
        }
        let mid = bounds.height / 2

        NSColor.secondaryLabelColor.withAlphaComponent(0.45).setFill()
        var x: CGFloat = bounds.minX
        while x < bounds.maxX {
            NSRect(x: x, y: mid - 0.4, width: 2.4, height: 0.8).fill()
            x += 5
        }

        for i in 0..<n {
            let u = i < curUp.count ? curUp[i] : 0
            let d = i < curDown.count ? curDown[i] : 0
            let px = bounds.minX + CGFloat(i) * w
            let uh = CGFloat(u / peak) * (mid - 1)
            let dh = CGFloat(d / peak) * (mid - 1)
            if uh > 0.4 {
                Self.upNSCol.setFill()
                NSBezierPath(roundedRect: NSRect(x: px, y: mid, width: bw, height: uh), xRadius: 0.8, yRadius: 0.8).fill()
            }
            if dh > 0.4 {
                Self.downNSCol.setFill()
                NSBezierPath(roundedRect: NSRect(x: px, y: mid - dh, width: bw, height: dh), xRadius: 0.8, yRadius: 0.8).fill()
            }
        }
    }
}

struct NetChart: NSViewRepresentable {
    let up: [Double]
    let down: [Double]
    static let upCol = Color(red: 1.0, green: 0.38, blue: 0.38)
    static let downCol = Color(red: 0.35, green: 0.80, blue: 0.95)

    func makeNSView(context: Context) -> NetChartNSView {
        let v = NetChartNSView()
        v.up = up
        v.down = down
        return v
    }

    func updateNSView(_ nsView: NetChartNSView, context: Context) {
        nsView.up = up
        nsView.down = down
    }
}

// MARK: - Power Sankey

final class SankeyInterpolator {
    static let shared = SankeyInterpolator()
    var dispSourceW: Double = 0
    var dispSysW: Double = 0
    var dispChargeW: Double = 0
    private var lastTime: CFTimeInterval = 0

    func update(targetSource: Double, targetSys: Double, targetCharge: Double) -> (Double, Double, Double) {
        let now = CACurrentMediaTime()
        if lastTime == 0 || (now - lastTime) > 1.0 {
            lastTime = now
            dispSourceW = targetSource
            dispSysW = targetSys
            dispChargeW = targetCharge
            return (dispSourceW, dispSysW, dispChargeW)
        }
        let dt = min(0.1, max(0.001, now - lastTime))
        lastTime = now
        let f = 1.0 - exp(-dt * 12.0)
        dispSourceW += (targetSource - dispSourceW) * f
        dispSysW += (targetSys - dispSysW) * f
        if targetCharge <= 0 {
            dispChargeW = 0
        } else {
            dispChargeW += (targetCharge - dispChargeW) * f
        }
        return (dispSourceW, dispSysW, dispChargeW)
    }
}

struct PowerSankeyView: View {
    let adapterW: Double
    let batteryW: Double  // positive = charging, negative = discharging
    let systemW: Double
    let charging: Bool
    let accent: Color

    // ponytail: D3 palettes → Sino roles (ac/batt/sys)
    private static let ac   = Color(red: 0.22, green: 0.78, blue: 0.40)
    private static let batt = Color(red: 1.00, green: 0.62, blue: 0.04)
    private static let sys  = Color(red: 0.27, green: 0.61, blue: 0.96)

    var body: some View {
        // ponytail: sine ping-pong of blend center, ends pinned → Metal if still mid
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !App.shared.dropOpen || !Prefs.shared.animations)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let flow = t.truncatingRemainder(dividingBy: 2.4) / 2.4
            Canvas { ctx, size in
            let W = size.width, H = size.height
            let padL: CGFloat = 54
            let padR: CGFloat = 58
            let nodeW: CGFloat = 6
            let srcX = padL
            let dstX = max(srcX + nodeW + 28, W - padR - nodeW)

            let targetSourceW = charging ? (adapterW > 0 ? adapterW : systemW) : (systemW > 0 ? systemW : abs(batteryW))
            let targetSysW = max(systemW, 0.5)
            let targetChargeW = (charging && batteryW > 0) ? batteryW : 0.0

            let (sourceW, sysW, chargeW) = SankeyInterpolator.shared.update(
                targetSource: targetSourceW,
                targetSys: targetSysW,
                targetCharge: targetChargeW
            )
            let totalSink = sysW + chargeW
            let total = max(sourceW, totalSink, 0.5)

            let splitting = (charging && batteryW > 0) && chargeW > 0.05
            let maxH = splitting ? H * 0.68 : min(18, H * 0.52)
            let srcH = max(8, CGFloat(sourceW / total) * maxH)
            let sysH = max(7, CGFloat(sysW / total) * maxH)
            let chgH: CGFloat = splitting ? max(7, CGFloat(chargeW / total) * maxH) : 0
            let gap: CGFloat = splitting ? 10 : 0
            let rightH = sysH + chgH + gap

            let srcTop = (H - srcH) / 2
            let srcBot = srcTop + srcH
            let sysTop = (H - rightH) / 2
            let sysBot = sysTop + sysH
            let chgTop = sysBot + gap
            let chgBot = chgTop + chgH

            let sysRatio = totalSink > 0 ? CGFloat(sysW / totalSink) : 1
            let sysSliceH = chgH > 0 ? max(4, srcH * sysRatio) : srcH

            // tuck ribbons under node centers (d3-sankey overlap)
            let x0 = srcX + nodeW * 0.5
            let x1 = dstX + nodeW * 0.5
            let dx = x1 - x0
            let k: CGFloat = 0.5

            func ribbon(sy0: CGFloat, sy1: CGFloat, dy0: CGFloat, dy1: CGFloat) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: x0, y: sy0))
                p.addCurve(to: CGPoint(x: x1, y: dy0),
                           control1: CGPoint(x: x0 + dx * k, y: sy0),
                           control2: CGPoint(x: x1 - dx * k, y: dy0))
                p.addLine(to: CGPoint(x: x1, y: dy1))
                p.addCurve(to: CGPoint(x: x0, y: sy1),
                           control1: CGPoint(x: x1 - dx * k, y: dy1),
                           control2: CGPoint(x: x0 + dx * k, y: sy1))
                p.closeSubpath()
                return p
            }

            func edge(sy: CGFloat, dy: CGFloat) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: x0, y: sy))
                p.addCurve(to: CGPoint(x: x1, y: dy),
                           control1: CGPoint(x: x0 + dx * k, y: sy),
                           control2: CGPoint(x: x1 - dx * k, y: dy))
                return p
            }

            func fillRibbon(_ path: Path, from a: Color, to b: Color) {
                ctx.fill(path, with: .linearGradient(
                    Gradient(colors: [a.opacity(0.45), b.opacity(0.45)]),
                    startPoint: CGPoint(x: x0, y: 0),
                    endPoint: CGPoint(x: x1, y: 0)
                ))
                // Full-width continuous traveling sine wave (9 stops, broad crest).
                let tintStops: [Gradient.Stop] = (0...8).map { i in
                    let u = Double(i) / 8.0
                    let crest = 0.5 + 0.5 * sin((u - flow) * Double.pi * 2.0)
                    let base = i < 4 ? a : b
                    return .init(color: base.opacity(0.08 + 0.50 * crest), location: CGFloat(u))
                }
                let sheenStops: [Gradient.Stop] = (0...8).map { i in
                    let u = Double(i) / 8.0
                    let crest = pow(0.5 + 0.5 * sin((u - flow) * Double.pi * 2.0), 1.25)
                    return .init(color: .white.opacity(0.03 + 0.48 * crest), location: CGFloat(u))
                }
                ctx.fill(path, with: .linearGradient(
                    Gradient(stops: tintStops),
                    startPoint: CGPoint(x: x0, y: 0),
                    endPoint: CGPoint(x: x1, y: 0)
                ))
                ctx.fill(path, with: .linearGradient(
                    Gradient(stops: sheenStops),
                    startPoint: CGPoint(x: x0, y: 0),
                    endPoint: CGPoint(x: x1, y: 0)
                ))
            }

            func quietEdge(_ p: Path, from a: Color, to b: Color) {
                let grad = Gradient(colors: [a.opacity(0.36), b.opacity(0.36)])
                ctx.stroke(p, with: .linearGradient(grad, startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0)), lineWidth: 0.6)
            }

            let srcCol = charging ? Self.ac : Self.batt
            let sysPath = ribbon(sy0: srcTop, sy1: srcTop + sysSliceH, dy0: sysTop, dy1: sysBot)
            fillRibbon(sysPath, from: srcCol, to: Self.sys)
            quietEdge(edge(sy: srcTop, dy: sysTop), from: srcCol, to: Self.sys)
            quietEdge(edge(sy: srcTop + sysSliceH, dy: sysBot), from: srcCol, to: Self.sys)

            if chgH > 0 {
                let chgPath = ribbon(sy0: srcTop + sysSliceH, sy1: srcBot, dy0: chgTop, dy1: chgBot)
                fillRibbon(chgPath, from: srcCol, to: Self.batt)
                quietEdge(edge(sy: srcTop + sysSliceH, dy: chgTop), from: srcCol, to: Self.batt)
                quietEdge(edge(sy: srcBot, dy: chgBot), from: srcCol, to: Self.batt)
            }

            func bar(_ r: CGRect, _ c: Color) {
                ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(c))
            }
            bar(CGRect(x: srcX, y: srcTop, width: nodeW, height: srcH), srcCol)
            bar(CGRect(x: dstX, y: sysTop, width: nodeW, height: sysH), Self.sys)
            if chgH > 0 {
                bar(CGRect(x: dstX, y: chgTop, width: nodeW, height: chgH), Self.batt)
            }

            let titleF = Font.system(size: 9, weight: .medium)
            let valF = Font.system(size: 9.5, weight: .semibold).monospacedDigit()
            let srcTitle = charging ? "Adapter" : "Battery"
            let srcMid = srcTop + srcH / 2
            ctx.draw(Text(srcTitle).font(titleF).foregroundColor(.secondary),
                     at: CGPoint(x: srcX - 6, y: srcMid - 7), anchor: .trailing)
            ctx.draw(Text(watts(sourceW)).font(valF).foregroundColor(.primary),
                     at: CGPoint(x: srcX - 6, y: srcMid + 6), anchor: .trailing)

            let sysMid = sysTop + sysH / 2
            ctx.draw(Text("System").font(titleF).foregroundColor(.secondary),
                     at: CGPoint(x: dstX + nodeW + 6, y: sysMid - 7), anchor: .leading)
            ctx.draw(Text(watts(sysW)).font(valF).foregroundColor(.primary),
                     at: CGPoint(x: dstX + nodeW + 6, y: sysMid + 6), anchor: .leading)

            if chgH > 0 {
                let chgMid = chgTop + chgH / 2
                ctx.draw(Text("Charging").font(titleF).foregroundColor(.secondary),
                         at: CGPoint(x: dstX + nodeW + 6, y: chgMid - 7), anchor: .leading)
                ctx.draw(Text(watts(chargeW)).font(valF).foregroundColor(.primary),
                         at: CGPoint(x: dstX + nodeW + 6, y: chgMid + 6), anchor: .leading)
            }
        }
    }
}
}
