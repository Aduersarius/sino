import AppKit
import SwiftUI

final class DropPanel: NSPanel {
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }
}

final class CatcherView: NSView {
    var onDown: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(1.0 / 255.0).setFill()
        bounds.fill()
    }
    override func mouseDown(with event: NSEvent) { onDown?() }
    override func rightMouseDown(with event: NSEvent) { onDown?() }
    override func otherMouseDown(with event: NSEvent) { onDown?() }
}

struct FanSlider: NSViewRepresentable {
    var min: Double
    var max: Double
    var value: Double
    var onChange: (Double) -> Void

    final class Knob: NSSlider {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    final class Coord: NSObject {
        var onChange: (Double) -> Void = { _ in }
        @objc func changed(_ s: NSSlider) { onChange(s.doubleValue) }
    }
    func makeCoordinator() -> Coord { Coord() }
    func makeNSView(context: Context) -> NSSlider {
        let s = Knob()
        s.minValue = min
        s.maxValue = max
        s.doubleValue = value
        s.isContinuous = true
        s.controlSize = .small
        s.target = context.coordinator
        s.action = #selector(Coord.changed(_:))
        context.coordinator.onChange = onChange
        return s
    }
    func updateNSView(_ s: NSSlider, context: Context) {
        context.coordinator.onChange = onChange
        if abs(s.minValue - min) > 0.5 { s.minValue = min }
        if abs(s.maxValue - max) > 0.5 { s.maxValue = max }
        if abs(s.doubleValue - value) > 8 { s.doubleValue = value }
    }
}

struct ClickPad: NSViewRepresentable {
    var action: () -> Void
    var onAttach: ((ClickView) -> Void)? = nil
    func makeNSView(context: Context) -> ClickView {
        let v = ClickView()
        v.action = action
        onAttach?(v)
        return v
    }
    func updateNSView(_ v: ClickView, context: Context) {
        v.action = action
        onAttach?(v)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ClickView, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 20, height: proposal.height ?? 20)
    }
}

final class ClickView: NSView {
    var action: (() -> Void)?
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        autoresizingMask = [.width, .height]
        if let s = superview { frame = s.bounds }
    }
    override func layout() {
        super.layout()
        if let s = superview { frame = s.bounds }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        var r = bounds
        if r.width < 2 || r.height < 2, let s = superview {
            r = convert(s.bounds, from: s)
        }
        return r.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        action?()
    }
}

struct HoverPad: NSViewRepresentable {
    var tip: String? = nil
    var selected = false
    var captureHits = false
    var onClick: (() -> Void)? = nil
    var radius: CGFloat = 6
    func makeNSView(context: Context) -> HoverBG {
        let v = HoverBG()
        v.radius = radius
        v.selected = selected
        v.captureHits = captureHits
        v.onClick = onClick
        v.tip = tip
        return v
    }
    func updateNSView(_ v: HoverBG, context: Context) {
        v.radius = radius
        v.selected = selected
        v.captureHits = captureHits
        v.onClick = onClick
        v.tip = tip
        v.needsDisplay = true
        v.syncHover()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HoverBG, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 20, height: proposal.height ?? 20)
    }
}

// ponytail: HoverPad click (proven in this HUD) + key monitor. NSSearchField crashed / never got first-mouse.
struct ProcSearchField: View {
    @ObservedObject var app = App.shared
    var pal: Palette
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            if app.procSearchFocused {
                HStack(spacing: 0) {
                    if !app.procQuery.isEmpty {
                        Text(app.procQuery)
                            .font(.system(size: 10))
                            .lineLimit(1)
                    }
                    BlinkCaret()
                }
            } else if app.procQuery.isEmpty {
                Text("Search")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary.opacity(0.55))
            } else {
                Text(app.procQuery)
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 18, maxHeight: 18)
        .background(app.procSearchFocused ? pal.cardHover : pal.track, in: Capsule())
        .overlay {
            SearchPad()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct BlinkCaret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { tl in
            let on = Int(tl.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            Rectangle()
                .fill(Color.primary.opacity(on ? 0.45 : 0))
                .frame(width: 1, height: 10)
        }
    }
}

struct SearchPad: NSViewRepresentable {
    func makeNSView(context: Context) -> SearchPadView { SearchPadView() }
    func updateNSView(_ v: SearchPadView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SearchPadView, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 80, height: proposal.height ?? 18)
    }
}

final class SearchPadView: NSView {
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, !trackingAreas.contains(where: { $0.owner === self }) {
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {
        App.shared.focusProcSearch(from: self)
    }
    override func mouseUp(with event: NSEvent) {}
    override func draw(_ dirtyRect: NSRect) {
        guard hovering else { return }
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    }
}

final class ProcFieldHost: NSObject, NSTextFieldDelegate {
    let field: NSTextField
    override init() {
        field = NSTextField()
        super.init()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 10)
        (field.cell as? NSTextFieldCell)?.isScrollable = true
        (field.cell as? NSTextFieldCell)?.wraps = false
        field.delegate = self
    }
    func controlTextDidBeginEditing(_ obj: Notification) {
        if let tv = field.currentEditor() as? NSTextView {
            tv.insertionPointColor = .clear
        }
    }
    func controlTextDidChange(_ obj: Notification) {
        App.shared.procQuery = field.stringValue
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            App.shared.blurProcSearch()
            return true
        }
        return false
    }
}

struct Frost: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var behind: Bool
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 10
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        updateNSView(v, context: context)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.material = material
        v.blendingMode = behind ? .behindWindow : .withinWindow
    }
}

struct ScreenFrame: NSViewRepresentable {
    let id: App.Panel
    func makeNSView(context: Context) -> FrameProbe {
        let v = FrameProbe()
        v.id = id
        return v
    }
    func updateNSView(_ v: FrameProbe, context: Context) {
        v.id = id
        DispatchQueue.main.async { v.save() }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FrameProbe, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 256, height: proposal.height ?? 80)
    }
}

final class FrameProbe: NSView {
    var id: App.Panel?
    // Hits pass through to CPU segments / header chips. Hover uses tracking + pickHover.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            if let id { App.shared.cardFrames.removeValue(forKey: id) }
            trackingAreas.forEach(removeTrackingArea)
            return
        }
        armTracking()
        save()
    }
    override func layout() {
        super.layout()
        save()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        save()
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
    override func mouseEntered(with event: NSEvent) {
        save()
        App.shared.pickHover()
    }
    override func mouseMoved(with event: NSEvent) {
        App.shared.pickHover()
    }
    override func mouseExited(with event: NSEvent) {
        // Layout/rebuild synthesizes exited while the cursor is still on the card.
        App.shared.pickHover()
    }
    func save() {
        guard let id, let w = window, bounds.width > 1, bounds.height > 1 else { return }
        let inWindow: NSRect = convert(bounds, to: nil)
        App.shared.cardFrames[id] = w.convertToScreen(inWindow)
    }
}
