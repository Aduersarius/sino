import AppKit
import SwiftUI

final class FanCurveView: NSView {
    var points: [FanCurvePoint] = []
    var rpmLo = 2317.0
    var rpmHi = 6800.0
    var nowTemp = 0.0
    var nowRPM = 0.0
    var dark = true
    var onChange: ((Int, Double, Double) -> Void)?
    private var drag: Int?
    private var dragTemp = 0.0
    private var dragRPM = 0.0
    private let tLo = 30.0, tHi = 105.0
    private let padL: CGFloat = 46, padR: CGFloat = 10, padT: CGFloat = 16, padB: CGFloat = 26

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { false }

    private var plot: NSRect {
        NSRect(x: padL, y: padT, width: max(8, bounds.width - padL - padR), height: max(8, bounds.height - padT - padB))
    }

    private func pos(_ p: FanCurvePoint) -> NSPoint {
        let r = plot
        let x = r.minX + CGFloat((p.temp - tLo) / (tHi - tLo)) * r.width
        let u = (p.rpm - rpmLo) / max(1, rpmHi - rpmLo)
        return NSPoint(x: x, y: r.maxY - CGFloat(min(1, max(0, u))) * r.height)
    }

    private func values(_ loc: NSPoint) -> (Double, Double) {
        let r = plot
        let tx = min(1, max(0, Double((loc.x - r.minX) / max(1, r.width))))
        let ty = min(1, max(0, Double((r.maxY - loc.y) / max(1, r.height))))
        return (tLo + tx * (tHi - tLo), rpmLo + ty * (rpmHi - rpmLo))
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = plot
        let grid = dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.08)
        let ink = dark ? NSColor.white.withAlphaComponent(0.55) : NSColor.black.withAlphaComponent(0.55)
        let accent = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1)
        let box = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        (dark ? NSColor.white.withAlphaComponent(0.04) : NSColor.black.withAlphaComponent(0.03)).setFill()
        box.fill()
        grid.setStroke()
        box.lineWidth = 1
        box.stroke()

        let font = NSFont.systemFont(ofSize: 9)
        func label(_ s: String, _ at: NSPoint, _ align: NSTextAlignment) {
            let para = NSMutableParagraphStyle()
            para.alignment = align
            let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: para]
            let w: CGFloat = 52
            let x = align == .right ? at.x - w : (align == .center ? at.x - w / 2 : at.x)
            (s as NSString).draw(in: NSRect(x: x, y: at.y, width: w, height: 14), withAttributes: attr)
        }

        for i in 0...3 {
            let u = CGFloat(i) / 3
            let y = r.maxY - u * r.height
            let line = NSBezierPath()
            line.move(to: NSPoint(x: r.minX, y: y))
            line.line(to: NSPoint(x: r.maxX, y: y))
            line.lineWidth = 1
            grid.setStroke()
            line.stroke()
            let rpm = rpmLo + Double(u) * (rpmHi - rpmLo)
            label(String(format: "%.0f", rpm), NSPoint(x: r.minX - 4, y: y - 7), .right)
        }
        for t in [30.0, 55.0, 80.0, 105.0] {
            let x = r.minX + CGFloat((t - tLo) / (tHi - tLo)) * r.width
            label(String(format: "%.0f°", t), NSPoint(x: x, y: r.maxY + 4), .center)
        }

        if nowTemp >= tLo && nowTemp <= tHi {
            let x = r.minX + CGFloat((nowTemp - tLo) / (tHi - tLo)) * r.width
            let dash = NSBezierPath()
            dash.move(to: NSPoint(x: x, y: r.minY))
            dash.line(to: NSPoint(x: x, y: r.maxY))
            dash.lineWidth = 1
            NSColor.systemOrange.withAlphaComponent(0.7).setStroke()
            dash.setLineDash([3, 3], count: 2, phase: 0)
            dash.stroke()
            let nowP = FanCurvePoint(temp: nowTemp, rpm: nowRPM)
            let np = pos(nowP)
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: NSRect(x: np.x - 3.5, y: np.y - 3.5, width: 7, height: 7)).fill()
        }

        var live = points
        if let i = drag, live.indices.contains(i) {
            live[i] = FanCurvePoint(temp: dragTemp, rpm: dragRPM)
        }
        let path = NSBezierPath()
        path.lineWidth = 2
        path.lineJoinStyle = .round
        let steps = 48
        for i in 0...steps {
            let t = tLo + (tHi - tLo) * Double(i) / Double(steps)
            let q = pos(FanCurvePoint(temp: t, rpm: FanCurves.rpm(t, live)))
            if i == 0 { path.move(to: q) } else { path.line(to: q) }
        }
        accent.setStroke()
        path.stroke()
        if drag != nil {
            let q = pos(FanCurvePoint(temp: dragTemp, rpm: dragRPM))
            let hair = NSBezierPath()
            hair.lineWidth = 1
            hair.move(to: NSPoint(x: q.x, y: r.minY))
            hair.line(to: NSPoint(x: q.x, y: r.maxY))
            hair.move(to: NSPoint(x: r.minX, y: q.y))
            hair.line(to: NSPoint(x: r.maxX, y: q.y))
            hair.setLineDash([3, 2], count: 2, phase: 0)
            accent.withAlphaComponent(0.7).setStroke()
            hair.stroke()
            let pillFont = NSFont.systemFont(ofSize: 8.5, weight: .bold)
            let pillFg: [NSAttributedString.Key: Any] = [.font: pillFont, .foregroundColor: NSColor.white]
            func pill(_ s: String, atX cx: CGFloat, atY cy: CGFloat) {
                let size = (s as NSString).size(withAttributes: pillFg)
                let w = size.width + 8
                let h: CGFloat = 14
                let x = min(bounds.width - w - 2, max(2, cx - w / 2))
                let y = min(bounds.height - h - 2, max(2, cy - h / 2))
                let rect = NSRect(x: x, y: y, width: w, height: h)
                accent.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5).fill()
                (s as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.minY + 1.5), withAttributes: pillFg)
            }
            pill(String(format: "%.0f RPM", dragRPM), atX: r.minX - 22, atY: q.y)
            pill(String(format: "%.0f°C", dragTemp), atX: q.x, atY: r.maxY + 12)
        }
        for p in live {
            let q = pos(p)
            let knob = NSRect(x: q.x - 7, y: q.y - 7, width: 14, height: 14)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: knob).fill()
            accent.setStroke()
            let ring = NSBezierPath(ovalIn: knob.insetBy(dx: 0.5, dy: 0.5))
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        var best = -1
        var bestD = CGFloat(18)
        for (i, p) in points.enumerated() {
            let q = pos(p)
            let d = hypot(q.x - loc.x, q.y - loc.y)
            if d < bestD { bestD = d; best = i }
        }
        drag = best >= 0 ? best : nil
        if drag != nil { apply(loc) }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard drag != nil else { return }
        apply(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        needsDisplay = true
    }

    private func apply(_ loc: NSPoint) {
        guard let i = drag else { return }
        let v = values(loc)
        dragTemp = v.0
        dragRPM = v.1
        onChange?(i, v.0, v.1)
        needsDisplay = true
    }
}

struct FanCurveEditor: NSViewRepresentable {
    var points: [FanCurvePoint]
    var rpmLo: Double
    var rpmHi: Double
    var nowTemp: Double
    var nowRPM: Double
    var dark: Bool
    var onChange: (Int, Double, Double) -> Void

    func makeNSView(context: Context) -> FanCurveView {
        let v = FanCurveView()
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ v: FanCurveView, context: Context) {
        v.points = points
        v.rpmLo = rpmLo
        v.rpmHi = rpmHi
        v.nowTemp = nowTemp
        v.nowRPM = nowRPM
        v.dark = dark
        v.onChange = onChange
        v.needsDisplay = true
    }
}
