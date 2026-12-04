// Draws Notarie's app icon (App/AppIcon.icns) from code, so it can be
// rebuilt and changed without a design tool:
//
//   swift scripts/make-icon.swift            # writes App/AppIcon.icns
//   swift scripts/make-icon.swift out.png    # one 1024 px PNG, to look at
//
// A sheet of paper on a dark blue tile: a red sound wave above lines of
// text, audio becoming a transcript. The tile follows Apple's macOS icon
// grid (an 824 px rounded square on a 1024 px canvas).

import AppKit

let canvas: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Apple's continuous-corner rounded square, approximated by a superellipse.
func squircle(_ rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2, cx = rect.midX, cy = rect.midY
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func draw(_ ctx: CGContext) {
    // Coordinates below are in a 1024 canvas with y going up.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = squircle(tile)

    // Drop shadow under the tile, as macOS icons have.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
    ctx.addPath(tilePath)
    ctx.setFillColor(color(0x1B2560))
    ctx.fillPath()
    ctx.restoreGState()

    // Tile: deep blue gradient, lighter at the top.
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0x3A55C8), color(0x1A2366)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // A soft highlight across the top.
    let shine = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [color(0xFFFFFF, 0.14), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(shine, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])
    ctx.restoreGState()

    // Paper sheet, slightly tilted, with a shadow.
    let sheet = CGRect(x: 272, y: 206, width: 480, height: 612)
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: -4 * .pi / 180)
    ctx.translateBy(x: -512, y: -512)

    let sheetPath = CGPath(roundedRect: sheet, cornerWidth: 44, cornerHeight: 44, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: color(0x060A2A, 0.45))
    ctx.addPath(sheetPath)
    ctx.setFillColor(color(0xFBF8F1))
    ctx.fillPath()
    ctx.restoreGState()

    // Sound wave: rounded bars across the top of the sheet.
    let heights: [CGFloat] = [34, 70, 120, 176, 128, 210, 150, 92, 168, 112, 60, 30]
    let barWidth: CGFloat = 22, gap: CGFloat = 12.5
    let waveWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
    var x = sheet.midX - waveWidth / 2
    let waveMid = sheet.maxY - 168
    ctx.setFillColor(color(0xF0473E))
    for h in heights {
        let bar = CGRect(x: x, y: waveMid - h / 2, width: barWidth, height: h)
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
        x += barWidth + gap
    }
    ctx.fillPath()

    // Transcript: lines of text below the wave.
    let lineHeight: CGFloat = 26
    let left = sheet.minX + 64
    let full = sheet.width - 128
    let lines: [(CGFloat, UInt32)] = [(0.42, 0x2A3577), (1.0, 0xA9AFC8), (0.86, 0xA9AFC8),
                                      (0.38, 0x2A3577), (0.94, 0xA9AFC8), (0.62, 0xA9AFC8)]
    var y = sheet.maxY - 316
    for (i, (fraction, hex)) in lines.enumerated() {
        if i == 3 { y -= 22 }  // a new speaker
        let r = CGRect(x: left, y: y, width: full * fraction, height: lineHeight)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: lineHeight / 2, cornerHeight: lineHeight / 2, transform: nil))
        ctx.setFillColor(color(hex))
        ctx.fillPath()
        y -= lineHeight + 22
    }
    ctx.restoreGState()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = gc.cgContext
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.scaleBy(x: CGFloat(size) / canvas, y: CGFloat(size) / canvas)
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    draw(ctx)
    gc.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments.dropFirst()
if let out = args.first {
    try png(size: 1024).write(to: URL(fileURLWithPath: out))
    print("wrote \(out)")
    exit(0)
}

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let out = repo.appendingPathComponent("App/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run()
p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard p.terminationStatus == 0 else { print("iconutil failed"); exit(1) }
print("wrote \(out.path)")
