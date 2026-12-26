import AppKit
import Foundation

struct MenuChip: Equatable {
    var label: String
    var value: String
    var batteryFrac: Double? = nil
    var charging = false
    var isNet = false
    var isCat = false
}

final class ExtraView: NSView {
    var chips: [MenuChip] = []
    var flashColor: NSColor?
    var flashAlpha: CGFloat = 0
    var catTick = 0
    var catAnimated = true
    override var isOpaque: Bool { false }
    override var isFlipped: Bool { true }

    func makeImage(scale: CGFloat = 2) -> NSImage {
        let size = NSSize(width: fittingWidth, height: max(bounds.height, 22))
        let s = max(1, scale.rounded(.up))
        let pxW = max(1, Int((size.width * s).rounded(.up)))
        let pxH = max(1, Int((size.height * s).rounded(.up)))
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: cs,
                  bitmapInfo: bitmapInfo
              ) else {
            return NSImage(size: size)
        }
        cg.translateBy(x: 0, y: CGFloat(pxH))
        cg.scaleBy(x: s, y: -s)
        let prevSize = bounds.size
        if prevSize != size { bounds = NSRect(origin: .zero, size: size) }
        let ctx = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .none
        draw(NSRect(origin: .zero, size: size))
        guard let cgImg = cg.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cgImg, size: size)
    }

    // ponytail: name/% stack; battery = Stats xl 26×14, width 30 either way
    private let gap: CGFloat = 2
    private let labelFont: NSFont = .systemFont(ofSize: 8, weight: .regular)
    private let valueFont: NSFont = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private lazy var labelAttrs: [NSAttributedString.Key: Any] = [
        .font: labelFont, .foregroundColor: NSColor.labelColor
    ]
    private lazy var valueAttrs: [NSAttributedString.Key: Any] = [
        .font: valueFont, .foregroundColor: NSColor.labelColor
    ]

    private let netFont: NSFont = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    private lazy var netAttrs: [NSAttributedString.Key: Any] = [
        .font: netFont, .foregroundColor: NSColor.labelColor
    ]
    private let netUpColor = NSColor(srgbRed: 1, green: 0.38, blue: 0.38, alpha: 1)
    private let netDownColor = NSColor(srgbRed: 0.35, green: 0.80, blue: 0.95, alpha: 1)
    private lazy var pctValueWidth: CGFloat = ("100%" as NSString).size(withAttributes: valueAttrs).width
    private lazy var fanValueWidth: CGFloat = ("99999" as NSString).size(withAttributes: valueAttrs).width
    private var labelWidthCache: [String: CGFloat] = [:]

    private func netLine(_ s: String, up: Bool) -> NSAttributedString {
        let a = NSMutableAttributedString(string: s, attributes: netAttrs)
        if !s.isEmpty {
            a.addAttribute(.foregroundColor, value: up ? netUpColor : netDownColor, range: NSRange(location: 0, length: 1))
        }
        return a
    }

    func chipWidth(_ c: MenuChip) -> CGFloat {
        if c.isCat { return 21 }
        if c.batteryFrac != nil { return 30 }
        if c.isNet { return 66 }
        let lw: CGFloat
        if let cached = labelWidthCache[c.label] {
            lw = cached
        } else {
            lw = (c.label as NSString).size(withAttributes: labelAttrs).width
            labelWidthCache[c.label] = lw
        }
        let vw = c.label == "FAN" ? fanValueWidth : pctValueWidth
        return ceil(max(lw, vw) + 2)
    }

    private let catGap: CGFloat = 14

    var fittingWidth: CGFloat {
        guard !chips.isEmpty else { return 40 }
        var w = chips.map(chipWidth).reduce(0, +) + 4
        for (i, c) in chips.enumerated() {
            if i < chips.count - 1 {
                w += c.isCat ? catGap : gap
            }
        }
        return w
    }

    override func draw(_ dirtyRect: NSRect) {
        if flashAlpha > 0, let color = flashColor {
            let selRect = NSRect(x: 0, y: 0.5, width: bounds.width, height: bounds.height - 1)
            let path = NSBezierPath(roundedRect: selRect, xRadius: 4, yRadius: 4)
            color.withAlphaComponent(flashAlpha * 0.45).setFill()
            path.fill()
        }

        let labelH: CGFloat = 9
        let opts: NSString.DrawingOptions = [.usesLineFragmentOrigin]
        var x: CGFloat = 2
        for (i, c) in chips.enumerated() {
            let cw = chipWidth(c)
            if c.isCat {
                drawCat(NSRect(x: x, y: 0, width: cw, height: bounds.height))
            } else if let frac = c.batteryFrac {
                drawBattery(NSRect(x: x, y: 0, width: cw, height: bounds.height), frac: frac, text: c.value, charging: c.charging)
            } else if c.isNet {
                let half = floor(bounds.height / 2)
                netLine(c.label, up: true).draw(with: NSRect(x: x, y: 1, width: cw, height: half), options: opts)
                netLine(c.value, up: false).draw(with: NSRect(x: x, y: half, width: cw, height: bounds.height - half), options: opts)
            } else {
                (c.label as NSString).draw(with: NSRect(x: x, y: 0, width: cw, height: labelH), options: opts, attributes: labelAttrs)
                (c.value as NSString).draw(with: NSRect(x: x, y: labelH, width: cw, height: bounds.height - labelH), options: opts, attributes: valueAttrs)
            }
            let g = (c.isCat && i < chips.count - 1) ? catGap : gap
            x += cw + g
        }
    }

    // ponytail: 22×22 @ 1pt orange sitting tabby. No shadow.
    var catFrame: Int {
        guard catAnimated else { return 0 }
        return CatAnim.frame(at: catTick)
    }

    private static let catIdle = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOKKOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catBlink = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catTailWaveLeft = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOKKOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        ".KK....KDDOOOOOODK...",
        "KOOK...KDOOOLLOOODK..",
        "KDDK...KDDOOLLLLODK..",
        "KOOK...KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catEarDrag1 = [
        ".......KK........KK..",
        "......KOOK.......KKK.",
        "......KODOK.....KODOK",
        "......KODDOKKKKKODDOK",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOKKOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catEarDrag2 = [
        ".......KK............",
        "......KOOK.......KK..",
        "......KODOK....KKDOK.",
        "......KODDOKKKKOOODK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOOOOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catLick1 = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOKTTKOOOOK..",
        "......KKKOOOOOOOOK...",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catLick2 = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOKTTKOOOOK..",
        "......KKKOOTTTOOOK...",
        "..KK...KDDOOTTOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catLick3 = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOTTTTOOOOK..",
        "......KKKOOOOOOOOK...",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        ".KOOK..KDDOOLLLLODK..",
        "KDDK..KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catTailWaveRight = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOKKOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        "...KK..KDDOOOOOODK...",
        "..KOOK.KDOOOLLOOODK..",
        "..KDDK.KDDOOLLLLODK..",
        "..KOOK.KDDOOLLLLODK..",
        ".KDDK.KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catTailWaveTip = [
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOKKOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "......KKKOOOOOOOOK...",
        "....KK.KDDOOOOOODK...",
        "...KOOKKDOOOLLOOODK..",
        "..KDDK.KDDOOLLLLODK..",
        "..KOOK.KDDOOLLLLODK..",
        ".KDDK.KDOOOOLLLLODK..",
        "KOOK..KDDOOOLLLOODK..",
        "KDDK.KDOOODOOOKOODK..",
        "KOOK.KDDDOKDDOKODDK..",
        "KDDK.KDDDOKDDOKODDK..",
        "KOODKKOOOOKOOOKOODK..",
        "KDDDDKOOOOKDDOOKODDK.",
        ".KDDKDODDKDOOOKOOODK.",
        "..KKKKDOOKDOODKODDK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catLieDownTransition = [
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        "......KDOOODODODOODK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOOOOOOOOOOOK.",
        "......KOOKKOOOOKKOOK.",
        ".....KKDOKKOOOOKKODKK",
        "......KOOOOOKKOOOOOK.",
        ".....KKDDOOOKOOOOOODK",
        "......KOOOOKKKOOOOK..",
        "..KK...KDDOOOOOODK...",
        ".KOOK..KDOOOLLOOODK..",
        ".KDDK..KDDOOLLLLODK..",
        "KOOK..KKDDOOLLLLODK..",
        "KDDK.KDOOOOOLLLOODK..",
        "KOODKKOOODOOOKOODK...",
        "KDDDDKDDDOKDDOKODDK..",
        ".KDDKKOOOOKOOOKOODK..",
        "..KKKKDODDKDDOOKODK..",
        "......KKKKKKKKKKKKK.."
    ]

    private static let catSleepPoseA = [
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        ".....KKDOOODODODOODK.",
        "...KKDDOOOOOOOOOOOOK.",
        "..KDOOODODODODODDDOK.",
        ".KDOOOOOOOOOOOOOOOODK",
        ".KDOOOOOODOKKOOOOKKOD",
        "KDOOOOOOOOOOOKKOOOOOD",
        "KDDOOOOOODDDOOOKOOOOOD",
        "KOOKKDOOOOOOKKKOOOOOD",
        "KDDKKDOODDOOLLLLODKOD",
        "KOODKKDDKDDOLLLLODKOD",
        "KDDDDKKKDOOKKKKOODK..",
        ".KDDKDODDKDDOOOKODDK.",
        "..KKKKKKKKKKKKKKKKK.."
    ]

    private static let catSleepPoseB = [
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        ".....KKDOOODODODOODK.",
        "...KKDDOOOOOOOOOOOOK.",
        "..KDOOODODODODODDDOK.",
        ".KDOOOOOOOOOOOOOOOODK",
        ".KDOOOOOODOKKOOOOKKOD",
        "KDOOOOOOOOOOOKKOOOOOD",
        "KDDOOOOOODDDOOOKOOOOOD",
        "...KKDOOOOOOKKKOOOOOD",
        ".KOOKDOODDOOLLLLODKOD",
        "KDDKKKDDKDDOLLLLODKOD",
        "KOODKKKKDOOKKKKOODK..",
        "KDDDDKODDKDDOOOKODDK.",
        ".KKKKKKKKKKKKKKKKKK.."
    ]

    private static let catSleepPoseC = [
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".....................",
        ".......KK........KK..",
        "......KOOK......KOOK.",
        "......KODOK....KODOK.",
        "......KODDOKKKKODDOK.",
        "......KODDODODODDDOK.",
        ".....KKDOOODODODOODK.",
        "...KKDDOOOOOOOOOOOOK.",
        "..KDOOODODODODODDDOK.",
        ".KDOOOOOOOOOOOOOOOODK",
        ".KDOOOOOODOKKOOOOKKOD",
        "KDOOOOOOOOOOOKKOOOOOD",
        "KDDOOOOOODDDOOOKOOOOOD",
        "KDDOOOOOODDDOOOKOOOOOD",
        "......KOODDOOLLLLODKOD",
        "...KK.KDDKDDOLLLLODKOD",
        ".KOODKKKDOOKKKKOODK..",
        "KDDDDKODDKDDOOOKODDK.",
        ".KKKKKKKKKKKKKKKKKK.."
    ]

    private func currentCatSprite() -> [String] {
        switch catFrame {
        case 1: return Self.catBlink
        case 2: return Self.catTailWaveLeft
        case 5: return Self.catLick1
        case 6: return Self.catLick2
        case 7: return Self.catEarDrag1
        case 8: return Self.catEarDrag2
        case 9: return Self.catLick3
        case 10: return Self.catTailWaveRight
        case 11: return Self.catTailWaveTip
        case 16: return Self.catLieDownTransition
        case 17: return Self.catSleepPoseA
        case 18: return Self.catSleepPoseB
        case 19: return Self.catSleepPoseC
        default: return Self.catIdle
        }
    }

    private static let catPalette: [Character: NSColor] = [
        "K": NSColor(srgbRed: 0.14, green: 0.13, blue: 0.17, alpha: 1),
        "O": NSColor(srgbRed: 0.97, green: 0.58, blue: 0.19, alpha: 1),
        "D": NSColor(srgbRed: 0.85, green: 0.41, blue: 0.14, alpha: 1),
        "L": NSColor(srgbRed: 0.98, green: 0.73, blue: 0.41, alpha: 1),
        "T": NSColor(srgbRed: 0.93, green: 0.33, blue: 0.39, alpha: 1)
    ]
    private static var catSpriteCache: [Int: NSImage] = [:]

    private static func catSpriteImage(for frame: Int, rows: [String]) -> NSImage {
        if let cached = catSpriteCache[frame] { return cached }
        guard !rows.isEmpty else { return NSImage() }
        let cols = rows.map(\.count).max() ?? 0
        guard cols > 0 else { return NSImage() }
        let img = NSImage(size: NSSize(width: cols, height: rows.count))
        img.lockFocusFlipped(true)
        defer { img.unlockFocus() }
        NSGraphicsContext.current?.imageInterpolation = .none
        NSColor.clear.set()
        NSRect(origin: .zero, size: img.size).fill(using: .copy)
        for (j, row) in rows.enumerated() {
            for (i, ch) in row.enumerated() {
                guard let color = catPalette[ch] else { continue }
                color.setFill()
                NSRect(x: i, y: j, width: 1, height: 1).fill()
            }
        }
        catSpriteCache[frame] = img
        return img
    }

    private func drawCat(_ r: NSRect) {
        let sprite = currentCatSprite()
        let rows = CGFloat(sprite.count)
        let cols = CGFloat(sprite.first?.count ?? 21)
        let maxH: CGFloat = 21.0
        let s = min(maxH / rows, (r.width - 2) / cols)
        let ox = (r.minX + (r.width - cols * s) / 2).rounded()
        let oy = (r.minY + (r.height - rows * s) / 2).rounded()
        let img = Self.catSpriteImage(for: catFrame, rows: sprite)
        guard img.size.width > 0, img.size.height > 0 else { return }
        img.draw(
            in: NSRect(x: ox, y: oy, width: img.size.width * s, height: rows * s),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    private func drawBolt(_ box: NSRect, color: NSColor) {
        guard let img = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 6.5, weight: .bold).applying(.init(paletteColors: [color])))
        else { return }
        img.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawBattery(_ r: NSRect, frac: Double, text: String, charging: Bool) {
        let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ink = dark ? NSColor.white : NSColor.black
        let f = CGFloat(min(1, max(0, frac)))
        // Stats Kit/Widgets/Battery.swift xl: 26×14, r=3, 2×4 cap
        let bw: CGFloat = 26
        let bh: CGFloat = 14
        let y = ((r.height - bh) / 2).rounded()
        let body = NSRect(x: r.minX + 0.5, y: y, width: bw, height: bh)
        let rad: CGFloat = 3
        ink.withAlphaComponent(0.55).setStroke()
        let outline = NSBezierPath(roundedRect: body, xRadius: rad, yRadius: rad)
        outline.lineWidth = 1
        outline.stroke()
        ink.setFill()
        NSBezierPath(roundedRect: NSRect(x: body.maxX, y: body.midY - 2, width: 2, height: 4), xRadius: 1, yRadius: 1).fill()
        let inner = body.insetBy(dx: 1.5, dy: 1.5)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: inner, xRadius: 2, yRadius: 2).addClip()
        ink.withAlphaComponent(0.35).setFill()
        NSBezierPath(rect: NSRect(x: inner.minX, y: inner.minY, width: inner.width * f, height: inner.height)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        let s = text as NSString
        let sz = s.size(withAttributes: attrs)
        let boltW: CGFloat = charging ? 5 : 0
        let pack = sz.width + boltW
        let x0 = (body.midX - pack / 2).rounded()
        let y0 = (body.midY - sz.height / 2).rounded()
        s.draw(
            with: NSRect(x: x0, y: y0, width: ceil(sz.width), height: ceil(sz.height)),
            options: [.usesLineFragmentOrigin],
            attributes: attrs
        )
        if charging {
            drawBolt(NSRect(x: x0 + sz.width, y: (body.midY - 3.5).rounded(), width: 5, height: 7), color: ink)
        }
    }
}
