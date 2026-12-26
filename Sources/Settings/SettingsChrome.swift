import AppKit
import Carbon
import SwiftUI

enum Chrome {
    static func window(_ dark: Bool) -> Color {
        dark ? Color(red: 0.118, green: 0.118, blue: 0.118) : Color(red: 0.95, green: 0.95, blue: 0.97)
    }
    static func sidebar(_ dark: Bool) -> Color {
        dark ? Color(red: 0.133, green: 0.133, blue: 0.133) : Color(red: 0.98, green: 0.98, blue: 0.99)
    }
    static func sidebarBorder(_ dark: Bool) -> Color {
        dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }
    static func group(_ dark: Bool) -> Color {
        dark ? Color(red: 0.145, green: 0.145, blue: 0.145) : Color.white
    }
    static func cardBorder(_ dark: Bool) -> Color {
        dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }
    static func selected(_ dark: Bool) -> Color {
        dark ? Color(red: 0.23, green: 0.23, blue: 0.23) : Color.black.opacity(0.07)
    }
    static func badge(_ dark: Bool) -> Color {
        dark ? Color(red: 0.18, green: 0.18, blue: 0.19) : Color.black.opacity(0.06)
    }
    static func badgeBorder(_ dark: Bool) -> Color {
        dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }
    static let text: Font = .system(size: 13)
    static let title: Font = .system(size: 18, weight: .bold)
    static let section: Font = .system(size: 13, weight: .semibold)
    static let caption: Font = .system(size: 11)
    static let rail: CGFloat = 180
} 

struct SettingsGroup<Content: View>: View {
    @Environment(\.colorScheme) var scheme
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) { content }
            .background(Chrome.group(dark), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    let trailing: Trailing
    init(title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Chrome.text).foregroundStyle(.primary)
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

struct HoverFill: ViewModifier {
    var radius: CGFloat = 8
    var selected: Bool = false
    var hugPopup: Bool = false
    func body(content: Content) -> some View {
        // ponytail: NSTrackingArea — swiftc has no @State macro plugin
        content.overlay(HoverBGView(radius: radius, selected: selected, hugPopup: hugPopup))
    }
}

struct HoverBGView: NSViewRepresentable {
    var radius: CGFloat
    var selected: Bool
    var hugPopup: Bool = false
    func makeNSView(context: Context) -> HoverBG {
        let v = HoverBG()
        v.radius = radius
        v.selected = selected
        v.hugPopup = hugPopup
        return v
    }
    func updateNSView(_ v: HoverBG, context: Context) {
        v.radius = radius
        v.selected = selected
        v.hugPopup = hugPopup
        v.needsDisplay = true
        v.syncHover()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HoverBG, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 20, height: proposal.height ?? 20)
    }
}

final class HoverBG: NSView {
    var radius: CGFloat = 8
    var hugPopup = false
    var captureHits = false
    var onClick: (() -> Void)?
    var tip: String? {
        didSet {
            if hovering, let tip, !tip.isEmpty {
                TooltipManager.shared.show(tip, for: self)
            }
        }
    }
    var selected = false { didSet { needsDisplay = true } }
    var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            needsDisplay = true
            if hovering {
                startMonitoringMouse()
                if let tip, !tip.isEmpty {
                    TooltipManager.shared.show(tip, for: self)
                }
            } else {
                stopMonitoringMouse()
                TooltipManager.shared.hide(for: self)
            }
        }
    }
    var tracking = false
    var pressed = false { didSet { needsDisplay = true } }
    var mouseMonitor: Any?
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard captureHits || onClick != nil else { return nil }
        var r = bounds
        if r.width < 2 || r.height < 2, let s = superview {
            r = convert(s.bounds, from: s)
        }
        return r.contains(point) ? self : nil
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        autoresizingMask = [.width, .height]
        if let s = superview { frame = s.bounds }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { self.updateTrackingAreas() }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            hovering = false
        }
        super.viewWillMove(toWindow: newWindow)
    }
    deinit {
        stopMonitoringMouse()
        TooltipManager.shared.hideImmediately()
    }
    override func layout() {
        super.layout()
        if let s = superview { frame = s.bounds }
        updateTrackingAreas()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
        syncHover()
    }
    override func mouseEntered(with event: NSEvent) {
        syncHover(event)
    }
    override func mouseExited(with event: NSEvent) {
        hovering = false
    }
    override func mouseMoved(with event: NSEvent) {
        syncHover(event)
    }
    func syncHover(_ event: NSEvent? = nil) {
        guard let w = window, w.isVisible else {
            if hovering { hovering = false }
            return
        }
        let p: NSPoint
        if let event, event.window == w {
            p = convert(event.locationInWindow, from: nil)
        } else {
            let screenPt = NSEvent.mouseLocation
            let winPt = w.convertPoint(fromScreen: screenPt)
            p = convert(winPt, from: nil)
        }
        let inside = targetRect().contains(p)
        if hovering != inside {
            hovering = inside
        }
    }
    func startMonitoringMouse() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            guard let self else { return event }
            self.syncHover(event)
            return event
        }
    }
    func stopMonitoringMouse() {
        if let m = mouseMonitor {
            NSEvent.removeMonitor(m)
            mouseMonitor = nil
        }
    }
    override func mouseDown(with event: NSEvent) {
        TooltipManager.shared.hideImmediately()
        if onClick != nil {
            tracking = true
            pressed = true
            return
        }
        guard captureHits else { return }
        forward(event) { $0.mouseDown(with: $1) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard tracking else { return }
        pressed = targetRect().contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        if let onClick {
            let go = tracking && targetRect().contains(convert(event.locationInWindow, from: nil))
            tracking = false
            pressed = false
            if go { onClick() }
            syncHover()
            return
        }
        guard captureHits else { return }
        forward(event) { $0.mouseUp(with: $1) }
    }
    override func rightMouseDown(with event: NSEvent) {
        TooltipManager.shared.hideImmediately()
        guard onClick != nil || captureHits else { return }
        forward(event) { $0.rightMouseDown(with: $1) }
    }
    func forward(_ event: NSEvent, _ send: (NSView, NSEvent) -> Void) {
        guard let content = window?.contentView else { return }
        isHidden = true
        defer { isHidden = false }
        let p = content.convert(event.locationInWindow, from: nil)
        if let v = content.hitTest(p), v !== self { send(v, event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        let a: CGFloat
        if pressed { a = 0.22 }
        else if selected && hovering { a = 0.12 }
        else if selected { a = 0.08 }
        else if hovering { a = 0.10 }
        else { return }
        let r = targetRect()
        let rad = hugPopup ? min(r.height, r.width) / 2 : radius
        NSColor.labelColor.withAlphaComponent(a).setFill()
        NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad).fill()
    }
    func targetRect() -> NSRect {
        if hugPopup {
            if let p = nearestPopup() {
                return convert(p.bounds, from: p).integral
            }
            let h = min(bounds.height, 22)
            return NSRect(x: bounds.minX, y: bounds.midY - h / 2, width: bounds.width, height: h).integral
        }
        return bounds
    }
    func nearestPopup() -> NSPopUpButton? {
        var n: NSView? = superview
        while let cur = n {
            let hits = popups(in: cur).filter {
                convert($0.bounds, from: $0).intersects(bounds)
            }
            if let p = hits.min(by: {
                convert($0.bounds, from: $0).width < convert($1.bounds, from: $1).width
            }) { return p }
            n = cur.superview
        }
        return nil
    }
    func popups(in root: NSView) -> [NSPopUpButton] {
        var out: [NSPopUpButton] = []
        if let p = root as? NSPopUpButton { out.append(p) }
        for c in root.subviews { out.append(contentsOf: popups(in: c)) }
        return out
    }
}

extension View {
    func settingsHover(radius: CGFloat = 8, selected: Bool = false) -> some View {
        modifier(HoverFill(radius: radius, selected: selected))
    }
    func clickHover() -> some View {
        modifier(HoverFill(radius: 6, hugPopup: true))
    }
}

func shortcutString(keyCode: Int, modifiers: UInt) -> String {
    guard keyCode >= 0 else { return "None" }
    var s = ""
    if modifiers & UInt(controlKey) != 0 { s += "⌃" }
    if modifiers & UInt(optionKey) != 0 { s += "⌥" }
    if modifiers & UInt(shiftKey) != 0 { s += "⇧" }
    if modifiers & UInt(cmdKey) != 0 { s += "⌘" }

    switch keyCode {
    case kVK_ANSI_A: s += "A"
    case kVK_ANSI_B: s += "B"
    case kVK_ANSI_C: s += "C"
    case kVK_ANSI_D: s += "D"
    case kVK_ANSI_E: s += "E"
    case kVK_ANSI_F: s += "F"
    case kVK_ANSI_G: s += "G"
    case kVK_ANSI_H: s += "H"
    case kVK_ANSI_I: s += "I"
    case kVK_ANSI_J: s += "J"
    case kVK_ANSI_K: s += "K"
    case kVK_ANSI_L: s += "L"
    case kVK_ANSI_M: s += "M"
    case kVK_ANSI_N: s += "N"
    case kVK_ANSI_O: s += "O"
    case kVK_ANSI_P: s += "P"
    case kVK_ANSI_Q: s += "Q"
    case kVK_ANSI_R: s += "R"
    case kVK_ANSI_S: s += "S"
    case kVK_ANSI_T: s += "T"
    case kVK_ANSI_U: s += "U"
    case kVK_ANSI_V: s += "V"
    case kVK_ANSI_W: s += "W"
    case kVK_ANSI_X: s += "X"
    case kVK_ANSI_Y: s += "Y"
    case kVK_ANSI_Z: s += "Z"
    case kVK_ANSI_0: s += "0"
    case kVK_ANSI_1: s += "1"
    case kVK_ANSI_2: s += "2"
    case kVK_ANSI_3: s += "3"
    case kVK_ANSI_4: s += "4"
    case kVK_ANSI_5: s += "5"
    case kVK_ANSI_6: s += "6"
    case kVK_ANSI_7: s += "7"
    case kVK_ANSI_8: s += "8"
    case kVK_ANSI_9: s += "9"
    case kVK_Space: s += "Space"
    case kVK_Return: s += "↩"
    case kVK_Tab: s += "⇥"
    case kVK_F1: s += "F1"
    case kVK_F2: s += "F2"
    case kVK_F3: s += "F3"
    case kVK_F4: s += "F4"
    case kVK_F5: s += "F5"
    case kVK_F6: s += "F6"
    case kVK_F7: s += "F7"
    case kVK_F8: s += "F8"
    case kVK_F9: s += "F9"
    case kVK_F10: s += "F10"
    case kVK_F11: s += "F11"
    case kVK_F12: s += "F12"
    default: s += "Key(\(keyCode))"
    }
    return s
}

struct AwakeShortcutRow: NSViewRepresentable {
    @ObservedObject var prefs: Prefs

    func makeNSView(context: Context) -> AwakeShortcutView {
        let v = AwakeShortcutView()
        v.prefs = prefs
        return v
    }

    func updateNSView(_ nsView: AwakeShortcutView, context: Context) {
        nsView.prefs = prefs
        nsView.updateUI()
    }
}

final class AwakeShortcutView: NSView {
    var prefs: Prefs?
    let button = NSButton(title: "", target: nil, action: nil)
    let clearButton = NSButton(title: "Clear", target: nil, action: nil)
    var recording = false
    var monitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        stopRecording()
    }

    func setup() {
        button.bezelStyle = .rounded
        button.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        button.target = self
        button.action = #selector(buttonClicked)

        clearButton.bezelStyle = .inline
        clearButton.font = .systemFont(ofSize: 11)
        clearButton.target = self
        clearButton.action = #selector(clearClicked)

        addSubview(button)
        addSubview(clearButton)
    }

    override func layout() {
        super.layout()
        button.sizeToFit()
        clearButton.sizeToFit()

        let btnW = max(70, button.frame.width + 12)
        let btnH: CGFloat = 22
        button.frame = NSRect(x: 0, y: (bounds.height - btnH) / 2, width: btnW, height: btnH)

        let clrW = clearButton.frame.width + 6
        let clrH: CGFloat = 18
        clearButton.frame = NSRect(x: btnW + 6, y: (bounds.height - clrH) / 2, width: clrW, height: clrH)
    }

    override var intrinsicContentSize: NSSize {
        button.sizeToFit()
        clearButton.sizeToFit()
        let btnW = max(70, button.frame.width + 12)
        let clrW = (prefs?.awakeShortcutKeyCode ?? -1) >= 0 && !recording ? clearButton.frame.width + 12 : 0
        return NSSize(width: btnW + clrW, height: 24)
    }

    func updateUI() {
        guard !recording else {
            button.title = "Type shortcut…"
            clearButton.isHidden = true
            invalidateIntrinsicContentSize()
            needsLayout = true
            return
        }
        let code = prefs?.awakeShortcutKeyCode ?? -1
        let mods = prefs?.awakeShortcutModifiers ?? 0
        button.title = shortcutString(keyCode: code, modifiers: mods)
        clearButton.isHidden = (code < 0)
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    @objc private func buttonClicked() {
        if recording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    @objc private func clearClicked() {
        stopRecording()
        prefs?.setAwakeShortcut(keyCode: -1, modifiers: 0)
        updateUI()
    }

    func startRecording() {
        stopRecording()
        recording = true
        updateUI()

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Esc
                self.stopRecording()
                return nil
            }
            if event.keyCode == 51 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { // Backspace
                self.prefs?.setAwakeShortcut(keyCode: -1, modifiers: 0)
                self.stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let isFKey = (event.keyCode >= 96 && event.keyCode <= 101) || event.keyCode == 103 || event.keyCode == 109 || event.keyCode == 111 || event.keyCode == 118 || event.keyCode == 120 || event.keyCode == 122
            if !flags.isEmpty || isFKey {
                var carbonMods: UInt = 0
                if flags.contains(.command) { carbonMods |= UInt(cmdKey) }
                if flags.contains(.option) { carbonMods |= UInt(optionKey) }
                if flags.contains(.control) { carbonMods |= UInt(controlKey) }
                if flags.contains(.shift) { carbonMods |= UInt(shiftKey) }
                self.prefs?.setAwakeShortcut(keyCode: Int(event.keyCode), modifiers: carbonMods)
                self.stopRecording()
                return nil
            }
            return nil
        }
    }

    func stopRecording() {
        recording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        updateUI()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            stopRecording()
        }
        super.viewWillMove(toWindow: newWindow)
    }
}
