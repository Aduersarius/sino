import AppKit
import Foundation

final class TooltipPanel: NSPanel {
    private let frost: NSVisualEffectView = {
        let v = NSVisualEffectView()
        v.state = .active
        v.blendingMode = .behindWindow
        v.wantsLayer = true
        v.layer?.cornerRadius = 6
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }()

    private let label: NSTextField = {
        let t = NSTextField(labelWithString: "")
        t.font = .systemFont(ofSize: 11, weight: .medium)
        t.textColor = .labelColor
        t.drawsBackground = false
        t.isBordered = false
        t.alignment = .center
        return t
    }()

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        frost.addSubview(label)
        contentView = frost
    }

    func update(text: String, for view: NSView, in win: NSWindow) {
        if parent != win {
            parent?.removeChildWindow(self)
            win.addChildWindow(self, ordered: .above)
        }
        label.stringValue = text
        label.sizeToFit()
        let padX: CGFloat = 8
        let padY: CGFloat = 4
        let w = ceil(label.frame.width) + padX * 2
        let h = ceil(label.frame.height) + padY * 2
        let sz = NSSize(width: max(w, 28), height: max(h, 18))

        frost.material = Prefs.shared.frostMaterial
        let px = 1.0 / (win.backingScaleFactor > 0 ? win.backingScaleFactor : 2.0)
        frost.layer?.borderWidth = px
        frost.layer?.borderColor = Prefs.shared.strokeNS.cgColor
        frost.layer?.cornerRadius = 6

        let y0 = ((sz.height - ceil(label.frame.height)) / 2).rounded()
        label.frame = NSRect(x: padX, y: y0, width: ceil(label.frame.width), height: ceil(label.frame.height))
        frost.frame = NSRect(origin: .zero, size: sz)
        setContentSize(sz)

        level = NSWindow.Level(rawValue: win.level.rawValue + 1)

        let top = NSPoint(x: view.bounds.midX, y: view.isFlipped ? 0 : view.bounds.height)
        let inWin = view.convert(top, to: nil)
        let scr = win.convertToScreen(NSRect(origin: inWin, size: .zero)).origin

        var x = (scr.x - sz.width / 2).rounded()
        let y = scr.y + 6

        if let screen = win.screen {
            let minX = screen.visibleFrame.minX + 4
            let maxX = screen.visibleFrame.maxX - sz.width - 4
            x = max(minX, min(x, maxX))
        }

        setFrame(NSRect(x: x, y: y, width: sz.width, height: sz.height), display: true)
        invalidateShadow()
        orderFrontRegardless()
    }
}

final class TooltipManager {
    static let shared = TooltipManager()
    private var tipPanel: TooltipPanel?
    private var showTimer: Timer?
    private var hideTimer: Timer?
    private weak var currentView: NSView?
    private(set) var isShowing = false

    func show(_ text: String, for view: NSView) {
        hideTimer?.invalidate()
        hideTimer = nil

        if currentView === view && isShowing { return }
        currentView = view

        showTimer?.invalidate()

        if isShowing {
            display(text, for: view)
        } else {
            showTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self, weak view] _ in
                guard let self, let view, self.currentView === view else { return }
                self.display(text, for: view)
            }
        }
    }

    func hide(for view: NSView? = nil) {
        if let view, currentView !== view { return }
        showTimer?.invalidate()
        showTimer = nil

        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.tipPanel?.orderOut(nil)
            self.isShowing = false
            self.currentView = nil
        }
    }

    func hideImmediately() {
        showTimer?.invalidate()
        showTimer = nil
        hideTimer?.invalidate()
        hideTimer = nil
        if let p = tipPanel {
            p.parent?.removeChildWindow(p)
            p.orderOut(nil)
        }
        isShowing = false
        currentView = nil
    }

    private func display(_ text: String, for view: NSView) {
        guard let win = view.window, !text.isEmpty else { hideImmediately(); return }
        let panel = tipPanel ?? TooltipPanel()
        tipPanel = panel
        panel.update(text: text, for: view, in: win)
        isShowing = true
    }
}
