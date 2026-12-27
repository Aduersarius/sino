import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let srcUrl = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : root.appendingPathComponent("Assets/gen/c3-smug-cat.jpg")
let outDir = root.appendingPathComponent("Assets")
let iconsetDir = outDir.appendingPathComponent("AppIcon.iconset")

guard let srcImg = NSImage(contentsOf: srcUrl) else {
    fputs("Error: Could not load source image from \(srcUrl.path)\n", stderr)
    exit(1)
}

func squirclePath(in rect: CGRect, n: Double = 4.6, steps: Int = 400) -> CGPath {
    let p = CGMutablePath()
    let cx = rect.midX, cy = rect.midY
    let rx = rect.width * 0.5, ry = rect.height * 0.5
    let invN = 2.0 / n
    for i in 0...steps {
        let t = (Double(i) / Double(steps)) * 2.0 * Double.pi
        let ct = cos(t), st = sin(t)
        let x = cx + rx * CGFloat((ct >= 0 ? 1.0 : -1.0) * pow(abs(ct), invN))
        let y = cy + ry * CGFloat((st >= 0 ? 1.0 : -1.0) * pow(abs(st), invN))
        if i == 0 {
            p.move(to: CGPoint(x: x, y: y))
        } else {
            p.addLine(to: CGPoint(x: x, y: y))
        }
    }
    p.closeSubpath()
    return p
}

// Render master at 2048x2048 for razor-clean downsampling across every iconset size.
let masterSize = 2048
let s = CGFloat(masterSize)
let masterRep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: masterSize,
    pixelsHigh: masterSize,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: masterSize * 4,
    bitsPerPixel: 32
)!

NSGraphicsContext.saveGraphicsState()
let masterCtx = NSGraphicsContext(bitmapImageRep: masterRep)!
masterCtx.shouldAntialias = true
masterCtx.imageInterpolation = .high
NSGraphicsContext.current = masterCtx
let cg = masterCtx.cgContext

cg.clear(CGRect(x: 0, y: 0, width: s, height: s))

// Official macOS HIG grid: 824x824 centered inside 1024x1024 canvas.
let pad = s * (100.0 / 1024.0)
let iconRect = CGRect(x: pad, y: pad, width: s - pad * 2.0, height: s - pad * 2.0)
let squircle = squirclePath(in: iconRect)

// Tight ambient contact shadow (fits cleanly inside the 100px HIG margin).
cg.saveGState()
cg.setShadow(
    offset: CGSize(width: 0, height: -s * 0.012),
    blur: s * 0.024,
    color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.44)
)
cg.addPath(squircle)
cg.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
cg.fillPath()
cg.restoreGState()

// Clip to squircle and draw zoomed full-bleed source artwork.
cg.saveGState()
cg.addPath(squircle)
cg.clip()

let zoom: CGFloat = 1.04
let side = min(srcImg.size.width, srcImg.size.height) / zoom
let cropRect = NSRect(
    x: (srcImg.size.width - side) * 0.5,
    y: (srcImg.size.height - side) * 0.5,
    width: side,
    height: side
)
srcImg.draw(in: iconRect, from: cropRect, operation: .sourceOver, fraction: 1.0)

// Crisp Fresnel glass rim highlight so the dark tile separates sharply in dark mode.
let innerSquircle = squirclePath(in: iconRect.insetBy(dx: s * (1.8 / 1024.0), dy: s * (1.8 / 1024.0)))
cg.saveGState()
cg.addPath(innerSquircle.copy(strokingWithWidth: s * (3.6 / 1024.0), lineCap: .round, lineJoin: .round, miterLimit: 4))
cg.clip()
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let rimGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.46),
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14),
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08),
        CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28),
    ] as CFArray,
    locations: [0.0, 0.25, 0.72, 1.0]
)!
cg.drawLinearGradient(
    rimGrad,
    start: CGPoint(x: iconRect.midX, y: iconRect.maxY),
    end: CGPoint(x: iconRect.midX, y: iconRect.minY),
    options: []
)
cg.restoreGState()
cg.restoreGState()

// Hairline dark outer edge for crisp separation on light backgrounds.
let outerSquircle = squirclePath(in: iconRect.insetBy(dx: s * (0.6 / 1024.0), dy: s * (0.6 / 1024.0)))
cg.addPath(outerSquircle)
cg.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45))
cg.setLineWidth(s * (1.4 / 1024.0))
cg.strokePath()

NSGraphicsContext.restoreGraphicsState()

let masterImg = NSImage(size: NSSize(width: masterSize, height: masterSize))
masterImg.addRepresentation(masterRep)

func render(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: size * 4,
        bitsPerPixel: 32
    )!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    ctx.shouldAntialias = true
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()
    masterImg.draw(
        in: NSRect(x: 0, y: 0, width: size, height: size),
        from: .zero,
        operation: .copy,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) {
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: url)
}

let rep1024 = render(size: 1024)
let icon1024Url = outDir.appendingPathComponent("AppIcon-1024.png")
writePNG(rep1024, to: icon1024Url)
print("Saved \(icon1024Url.path)")

let pairs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

var cache: [Int: NSBitmapImageRep] = [1024: rep1024]
for (sz, name) in pairs {
    if cache[sz] == nil {
        cache[sz] = render(size: sz)
    }
    writePNG(cache[sz]!, to: iconsetDir.appendingPathComponent(name))
}
print("Generated all icons in \(iconsetDir.path)")

let icnsUrl = outDir.appendingPathComponent("AppIcon.icns")
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsUrl.path]
try! proc.run()
proc.waitUntilExit()

if proc.terminationStatus == 0 {
    print("Successfully built \(icnsUrl.path)")
} else {
    fputs("Error running iconutil (status \(proc.terminationStatus))\n", stderr)
    exit(1)
}
