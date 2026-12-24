import AppKit

// Finder uses points, measured from the upper left of the content area.
let canvas = CGSize(width: 780, height: 490)
let ink = 0x583b30
let sepia = 0x765c4c
let gold = 0xf1c05d
let paper = 0xfff8eb

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func render(_ size: CGSize, pixels: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let scale = CGFloat(pixels) / size.width
    let height = Int((size.height * scale).rounded())
    let bitmap = CGContext(data: nil, width: pixels, height: height, bitsPerComponent: 8,
                           bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.translateBy(x: 0, y: CGFloat(height))
    bitmap.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let result = NSBitmapImageRep(cgImage: bitmap.makeImage()!)
    result.size = size
    return result
}

var context: CGContext { NSGraphicsContext.current!.cgContext }

func gradient(_ path: NSBezierPath, _ top: Int, _ bottom: Int) {
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: path, angle: 90)
}

func stroke(_ path: NSBezierPath, _ rgb: Int, _ width: CGFloat, alpha: CGFloat = 1) {
    color(rgb, alpha).setStroke()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
}

func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight,
          rgb: Int = ink, center: Bool = false) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let label = NSAttributedString(string: value, attributes: [
        .font: font, .foregroundColor: color(rgb),
    ])
    let bounds = label.size()
    label.draw(at: CGPoint(x: x - (center ? bounds.width / 2 : 0), y: y - bounds.height / 2))
}

// Original lettering. All outlines share a baseline at 100, before the italic shear.
// Counters are cut out using even-odd fill rather than painted in a fixed colour.
private extension NSBezierPath {
    func move(_ x: CGFloat, _ y: CGFloat) { move(to: CGPoint(x: x, y: y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { line(to: CGPoint(x: x, y: y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        curve(to: CGPoint(x: x, y: y), controlPoint1: CGPoint(x: a, y: b), controlPoint2: CGPoint(x: c, y: d))
    }
}

enum Letter {
    case capital, e, t, o, n, g, u

    func outline(compact: Bool = false) -> NSBezierPath {
        let p = NSBezierPath()
        p.windingRule = .evenOdd
        switch self {
        case .capital:
            p.move(-5, 34)
            p.curve(-12, 14, 9, 0, 46, 0)
            p.curve(73, 0, 86, 11, 86, 29)
            p.curve(86, 46, 73, 56, 55, 60)
            if compact {
                p.curve(71, 68, 70, 86, 95, 89)
                p.curve(94, 97, 86, 102, 77, 102)
                p.curve(53, 102, 54, 74, 38, 66)
            } else {
                p.curve(74, 70, 68, 111, 125, 109)
                p.curve(128, 109, 129, 112, 126, 114)
                p.curve(117, 121, 105, 124, 94, 124)
                p.curve(51, 124, 57, 77, 38, 66)
            }
            p.line(38, 84)
            p.curve(38, 98, 27, 102, 11, 100)
            p.line(11, 24)
            p.curve(5, 26, 0, 30, -5, 34)
            p.close()
            p.move(38, 16)
            p.line(38, 51)
            p.curve(52, 50, 61, 43, 61, 30)
            p.curve(61, 19, 52, 14, 38, 16)
        case .e:
            p.move(24, 77)
            p.curve(29, 89, 46, 86, 59, 74)
            p.curve(64, 76, 65, 83, 61, 89)
            p.curve(55, 98, 43, 102, 31, 102)
            p.curve(12, 102, 0, 90, 0, 70)
            p.curve(0, 46, 17, 29, 39, 29)
            p.curve(54, 29, 64, 37, 64, 50)
            p.curve(64, 66, 48, 74, 24, 77)
            p.close()
            p.move(22, 65)
            p.curve(36, 61, 44, 55, 44, 47)
            p.curve(44, 44, 42, 42, 39, 42)
            p.curve(31, 42, 23, 52, 22, 65)
        case .t:
            p.move(9, 34)
            p.curve(9, 18, 19, 11, 34, 12)
            p.line(34, 31)
            p.line(56, 31)
            p.curve(54, 42, 48, 47, 34, 47)
            p.line(34, 74)
            p.curve(34, 84, 40, 87, 51, 79)
            p.curve(54, 91, 44, 102, 29, 102)
            p.curve(15, 102, 9, 94, 9, 80)
            p.line(9, 47)
            p.line(-2, 47)
            p.curve(-2, 41, 2, 36, 9, 34)
        case .o:
            p.move(32, 102)
            p.curve(12, 102, 0, 90, 0, 70)
            p.curve(0, 46, 15, 29, 37, 29)
            p.curve(57, 29, 69, 41, 69, 61)
            p.curve(69, 86, 55, 102, 32, 102)
            p.close()
            p.move(32, 88)
            p.curve(41, 88, 45, 74, 45, 56)
            p.curve(45, 47, 43, 43, 37, 43)
            p.curve(29, 43, 24, 58, 24, 75)
            p.curve(24, 84, 27, 88, 32, 88)
        case .n:
            p.move(0, 100)
            p.line(0, 48)
            p.curve(0, 35, 8, 30, 22, 30)
            p.line(23, 41)
            p.curve(29, 33, 37, 29, 47, 29)
            p.curve(60, 29, 67, 36, 67, 50)
            p.line(67, 84)
            p.curve(67, 97, 58, 102, 43, 100)
            p.line(43, 55)
            p.curve(43, 40, 24, 50, 24, 65)
            p.line(24, 83)
            p.curve(24, 97, 16, 102, 0, 100)
        case .g:
            p.move(44, 41)
            p.curve(48, 33, 57, 29, 69, 30)
            p.line(69, 94)
            p.curve(69, 125, 45, 139, 8, 139)
            p.curve(-37, 139, -91, 119, -165, 125)
            p.curve(-171, 125, -171, 122, -166, 120)
            p.curve(-99, 98, -33, 120, 8, 120)
            p.curve(34, 120, 45, 111, 45, 91)
            p.curve(39, 98, 32, 101, 24, 101)
            p.curve(8, 101, 0, 91, 0, 72)
            p.curve(0, 47, 13, 29, 31, 29)
            p.curve(38, 29, 42, 33, 44, 41)
            p.close()
            p.move(31, 85)
            p.curve(40, 85, 45, 72, 45, 55)
            p.curve(45, 48, 43, 44, 38, 44)
            p.curve(29, 44, 24, 59, 24, 73)
            p.curve(24, 81, 26, 85, 31, 85)
        case .u:
            p.move(0, 47)
            p.curve(0, 34, 9, 29, 24, 30)
            p.line(24, 75)
            p.curve(24, 90, 43, 81, 43, 65)
            p.line(43, 47)
            p.curve(43, 34, 51, 29, 67, 30)
            p.line(67, 84)
            p.curve(67, 96, 59, 101, 45, 101)
            p.line(44, 90)
            p.curve(38, 98, 30, 102, 20, 102)
            p.curve(7, 102, 0, 95, 0, 81)
        }
        p.close()
        return p
    }
}

let cocoa = 0x462819
let amber = 0xf8b43e

func lettering(_ line: [(Letter, CGFloat)], _ rgb: Int, compact: Bool = false) {
    color(rgb).setFill()
    for (glyph, x) in line {
        let path = glyph.outline(compact: compact)
        path.transform(using: AffineTransform(m11: 1, m12: 0, m21: -0.19, m22: 1, tX: 19 + x, tY: 0))
        path.fill()
    }
}

let reLetters: [(Letter, CGFloat)] = [(.capital, 0), (.e, 82)]
let tongueLetters: [(Letter, CGFloat)] = [
    (.t, 0), (.o, 56), (.n, 133), (.g, 208), (.u, 285), (.e, 360),
]

func wordmark(x: CGFloat, y: CGFloat, width: CGFloat) {
    let g = context
    g.saveGState()
    defer { g.restoreGState() }
    g.translateBy(x: x, y: y)
    g.scaleBy(x: width / 580, y: width / 580)
    g.translateBy(x: -6, y: 0)
    lettering(reLetters, cocoa)
    g.translateBy(x: 153, y: 0)
    lettering(tongueLetters, cocoa)
}

func monogram(x: CGFloat, y: CGFloat, side: CGFloat, rgb: Int) {
    let g = context
    g.saveGState()
    defer { g.restoreGState() }
    g.translateBy(x: x - side / 2, y: y - side / 2)
    g.scaleBy(x: side / 100, y: side / 106)
    g.translateBy(x: -6, y: 2)
    lettering([(.capital, 0)], rgb, compact: true)
}

func header(_ version: String) {
    wordmark(x: 48, y: 22, width: 310)
    text("照常打字，在光标处看整句译文。", x: 51, y: 118, size: 18, weight: .medium)
    text("版本 \(version)    ·    macOS 13 及以上    ·    Apple 芯片和 Intel", x: 52, y: 151,
         size: 13, weight: .regular, rgb: sepia)

    // Echo the turning stroke of the g on a larger scale.
    let flourish = NSBezierPath()
    flourish.move(434, 127)
    flourish.curve(485, 80, 559, 188, 667, 68)
    flourish.curve(718, 11, 611, 10, 584, 99)
    flourish.curve(549, 191, 701, 138, 733, 93)
    flourish.curve(695, 126, 586, 165, 606, 97)
    flourish.curve(625, 34, 697, 29, 662, 66)
    flourish.curve(579, 157, 485, 35, 434, 127)
    flourish.close()
    gradient(flourish, amber, 0xe49626)

    let sweep = NSBezierPath()
    sweep.move(449, 148)
    sweep.curve(518, 100, 680, 126, 738, 45)
    sweep.curve(698, 141, 519, 120, 449, 148)
    sweep.close()
    color(cocoa).setFill()
    sweep.fill()
}

func background(_ version: String) {
    gradient(NSBezierPath(rect: CGRect(origin: .zero, size: canvas)), paper, 0xfffcf7)
    header(version)
    let dividers = NSBezierPath()
    dividers.move(to: CGPoint(x: 50, y: 185.5))
    dividers.line(to: CGPoint(x: 730, y: 185.5))
    for x: CGFloat in [275.5, 505.5] {
        dividers.move(to: CGPoint(x: x, y: 216))
        dividers.line(to: CGPoint(x: x, y: 293))
    }
    stroke(dividers, 0xddc4aa, 1, alpha: 0.57)

    // Keep the middle clear for the actual Finder icons and two lines of labels.
    let underline = NSBezierPath()
    underline.move(to: CGPoint(x: 103, y: 227))
    underline.curve(to: CGPoint(x: 217, y: 225), controlPoint1: CGPoint(x: 134, y: 224),
                    controlPoint2: CGPoint(x: 194, y: 223))
    stroke(underline, gold, 8, alpha: 0.66)
    text("双击安装或升级", x: 160, y: 220, size: 16, weight: .semibold, center: true)
    text("设置与快捷键", x: 390, y: 220, size: 14, weight: .medium, rgb: sepia, center: true)
    text("仅卸载系统版，保留个人数据", x: 620, y: 220, size: 14, weight: .regular, rgb: sepia, center: true)

    // The band under the filenames has 4.5:1 contrast with either black
    // or white lettering. The gradient only resumes below the second line.
    let shelf = NSBezierPath()
    shelf.move(to: CGPoint(x: 0, y: 280))
    shelf.curve(to: CGPoint(x: 390, y: 313), controlPoint1: CGPoint(x: 165, y: 334),
                controlPoint2: CGPoint(x: 238, y: 307))
    shelf.curve(to: CGPoint(x: 780, y: 284), controlPoint1: CGPoint(x: 544, y: 319),
                controlPoint2: CGPoint(x: 664, y: 283))
    shelf.line(to: CGPoint(x: 780, y: 490))
    shelf.line(to: CGPoint(x: 0, y: 490))
    shelf.close()
    let base = color(0x946d53)
    NSGradient(colorsAndLocations: (color(0xa27e61), 0), (base, 0.22),
               (base, 0.47), (color(0x654536), 1))!.draw(in: shelf, angle: 90)

    color(paper, 0.23).setFill()
    CGRect(x: 50, y: 408, width: 680, height: 1).fill()
    monogram(x: 216, y: 449, side: 22, rgb: paper)
    text("安装后，在屏幕右上角的输入法菜单中选择 Retongue。", x: 240, y: 449,
         size: 14, weight: .regular, rgb: paper)
}

func drawIcon(uninstall: Bool, pixels: Int) {
    let small = pixels <= 32
    let face = NSBezierPath(roundedRect: CGRect(x: 99, y: 96, width: 826, height: 826),
                            xRadius: 182, yRadius: 182)
    context.saveGState()
    let scale = context.ctm.a
    context.setShadow(offset: CGSize(width: 0, height: -20 * scale), blur: 31 * scale,
                      color: color(ink, 0.28).cgColor)
    color(cocoa).setFill()
    face.fill()
    context.restoreGState()
    gradient(face, 0x5b3729, 0x321a13)
    stroke(face, 0x402215, 4, alpha: 0.18)
    if small {
        monogram(x: uninstall ? 465 : 512, y: uninstall ? 437 : 508, side: uninstall ? 475 : 640, rgb: amber)
    } else {
        let g = context
        g.saveGState()
        g.translateBy(x: 512, y: uninstall ? 456 : 516)
        g.rotate(by: -9 * .pi / 180)
        if uninstall { g.scaleBy(x: 0.88, y: 0.88) }
        g.saveGState()
        g.translateBy(x: -249, y: -351)
        g.scaleBy(x: 3.15, y: 2.97)
        lettering(reLetters, amber)
        g.restoreGState()
        g.translateBy(x: -386, y: -21)
        g.scaleBy(x: 1.71, y: 2.32)
        lettering(tongueLetters, paper)
        g.restoreGState()
    }
    guard uninstall else { return }
    context.saveGState()
    defer { context.restoreGState() }
    if !small {
        context.translateBy(x: 790, y: 790)
        context.scaleBy(x: 0.83, y: 0.83)
        context.translateBy(x: -772.5, y: -772.5)
    }
    let badge = NSBezierPath(ovalIn: CGRect(x: 585, y: 585, width: 375, height: 375))
    context.saveGState()
    let unit = context.ctm.a
    context.setShadow(offset: CGSize(width: 0, height: -12 * unit), blur: 20 * unit,
                      color: color(ink, 0.3).cgColor)
    color(paper).setFill()
    badge.fill()
    context.restoreGState()
    let inset: CGFloat = small ? 15 : 20
    gradient(NSBezierPath(ovalIn: badge.bounds.insetBy(dx: inset, dy: inset)), 0xb6624e, 0x843c2c)
    color(0xffffff).setFill()
    let h: CGFloat = small ? 72 : 54
    NSBezierPath(roundedRect: CGRect(x: 671, y: 772.5 - h / 2, width: 203, height: h),
                 xRadius: h / 2, yRadius: h / 2).fill()
}

func writeIcon(_ name: String, to output: URL, uninstall: Bool) throws {
    // Encode each PNG in its ICNS slot explicitly. A 32 px bitmap can represent
    // a 32 pt icon at 1x or a 16 pt icon at 2x, which Finder treats separately.
    func block(_ type: String, _ payload: Data) -> Data {
        var size = UInt32(payload.count + 8).bigEndian
        return Data(type.utf8) + withUnsafeBytes(of: &size) { Data($0) } + payload
    }

    var payload = Data()
    for (points, plain, retina) in [(16, "icp4", "ic11"), (32, "icp5", "ic12"),
                                    (128, "ic07", "ic13"), (256, "ic08", "ic14"),
                                    (512, "ic09", "ic10")] {
        for (slot, scale) in [(plain, 1), (retina, 2)] {
            let pixels = points * scale
            let rep = render(CGSize(width: 1024, height: 1024), pixels: pixels) {
                drawIcon(uninstall: uninstall, pixels: pixels)
            }
            rep.size = CGSize(width: points, height: points)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            payload += block(slot, png)
        }
    }
    try block("icns", payload).write(to: output.appendingPathComponent(name + ".icns"), options: .atomic)
}

func writeTIFF(_ reps: [NSBitmapImageRep], to file: URL) throws {
    guard let data = NSBitmapImageRep.representationOfImageReps(in: reps, using: .tiff, properties: [
        .compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue,
    ]) else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: file, options: .atomic)
}

func writeTemplate(to target: URL) throws {
    let templates = [16, 32].map { width in
        render(CGSize(width: 16, height: 16), pixels: width) {
            monogram(x: 8, y: 8, side: 16, rgb: 0)
        }
    }
    try writeTIFF(templates, to: target)
}

func writeBrand(resources: URL, art: URL) throws {
    try writeIcon("Retongue", to: resources, uninstall: false)
    try writeTemplate(to: resources.appendingPathComponent("InputSourceIconTemplate.tiff"))
    let logo = render(CGSize(width: 1440, height: 380), pixels: 1440) {
        wordmark(x: 8, y: 10, width: 1424)
    }
    try logo.representation(using: .png, properties: [:])!
        .write(to: art.appendingPathComponent("Brand.png"), options: .atomic)
}

let args = CommandLine.arguments
if args.count == 2, args[1] == "--brand" {
    let art = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let root = art.deletingLastPathComponent().deletingLastPathComponent()
    try writeBrand(resources: root.appendingPathComponent("Resources"), art: art)
} else if args.count == 3, args[1] == "--template" {
    try writeTemplate(to: URL(fileURLWithPath: args[2]))
} else if args.count == 3 {
    let output = URL(fileURLWithPath: args[1], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let reps = [780, 1560].map { width in
        render(canvas, pixels: width) { background(args[2]) }
    }
    try writeTIFF(reps, to: output.appendingPathComponent("background.tiff"))
    try writeIcon("Volume", to: output, uninstall: false)
    try writeIcon("Uninstall", to: output, uninstall: true)
} else {
    fputs("usage: xcrun swift Artwork.swift --brand | --template <output.tiff> | <output directory> <version>\n", stderr)
    exit(2)
}
