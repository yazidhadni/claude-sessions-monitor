// Draws the app icon (Flight Deck palette, see docs/DESIGN.md) and writes Resources/AppIcon.icns.
// Three session cards on a dark slab: working (cyan), needs approval (amber, glowing), waiting (violet).
// Run from the repository root: swiftc -O Scripts/make-icon.swift -o build/make-icon && build/make-icon
import AppKit

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let cyan: UInt32 = 0x22D3EE, amber: UInt32 = 0xFFB020, violet: UInt32 = 0xA78BFA

/// Everything is laid out on Apple's 1024 pt icon grid (824 pt rounded square, 100 pt margin),
/// with a top-left origin, then scaled to `size`.
func drawIcon(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(size) / 1024
    ctx.scaleBy(x: s, y: -s)
    ctx.translateBy(x: 0, y: -1024)

    // Slab: drop shadow, then gradient fill clipped to the rounded square.
    let slab = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0x000000, 0.45))
    ctx.addPath(slab)
    ctx.setFillColor(rgb(0x07090D))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(slab)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: nil, colors: [rgb(0x1A2331), rgb(0x07090D)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    // Faint dot grid, as on the panel background.
    ctx.setFillColor(rgb(0xFFFFFF, 0.05))
    for x in stride(from: 136.0, through: 900, by: 36) {
        for y in stride(from: 136.0, through: 900, by: 36) {
            ctx.fillEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
        }
    }
    ctx.restoreGState()
    ctx.addPath(slab)
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.12))
    ctx.setLineWidth(4)
    ctx.strokePath()

    // Session cards.
    let cards: [(color: UInt32, glow: Bool, line: CGFloat)] = [(cyan, false, 330), (amber, true, 380), (violet, false, 270)]
    let cardHeight: CGFloat = 138, gap: CGFloat = 36, left: CGFloat = 176, width: CGFloat = 672
    var top = (1024 - (3 * cardHeight + 2 * gap)) / 2
    for card in cards {
        let rect = CGRect(x: left, y: top, width: width, height: cardHeight)
        let path = CGPath(roundedRect: rect, cornerWidth: 30, cornerHeight: 30, transform: nil)
        ctx.saveGState()
        if card.glow { ctx.setShadow(offset: .zero, blur: 46, color: rgb(card.color, 0.55)) }
        ctx.addPath(path)
        ctx.setFillColor(rgb(card.glow ? 0x1A1A16 : 0x111823))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(card.glow ? rgb(card.color, 0.85) : rgb(0xFFFFFF, 0.10))
        ctx.setLineWidth(card.glow ? 5 : 3)
        ctx.strokePath()

        // Status rail on the left edge.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 14, color: rgb(card.color, 0.7))
        ctx.addPath(CGPath(roundedRect: CGRect(x: left + 26, y: top + 26, width: 16, height: cardHeight - 52),
                           cornerWidth: 8, cornerHeight: 8, transform: nil))
        ctx.setFillColor(rgb(card.color))
        ctx.fillPath()
        ctx.restoreGState()

        // Two "text" lines: session name and activity.
        ctx.setFillColor(rgb(0xE8EEF6, 0.9))
        ctx.addPath(CGPath(roundedRect: CGRect(x: left + 76, y: top + 40, width: card.line, height: 22),
                           cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.fillPath()
        ctx.setFillColor(rgb(0x8B98A9, 0.75))
        ctx.addPath(CGPath(roundedRect: CGRect(x: left + 76, y: top + 80, width: card.line * 0.6, height: 18),
                           cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.fillPath()

        // Status light on the right.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 18, color: rgb(card.color, 0.9))
        ctx.setFillColor(rgb(card.color))
        ctx.fillEllipse(in: CGRect(x: left + width - 76, y: top + cardHeight / 2 - 20, width: 40, height: 40))
        ctx.restoreGState()

        top += cardHeight + gap
    }
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to path: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let root = FileManager.default.currentDirectoryPath
guard FileManager.default.fileExists(atPath: "\(root)/Scripts/make-icon.swift") else {
    fputs("run from the repository root\n", stderr)
    exit(1)
}
let iconset = "\(root)/build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    writePNG(drawIcon(size: base), to: "\(iconset)/icon_\(base)x\(base).png")
    writePNG(drawIcon(size: base * 2), to: "\(iconset)/icon_\(base)x\(base)@2x.png")
}
try? FileManager.default.createDirectory(atPath: "\(root)/Resources", withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset, "-o", "\(root)/Resources/AppIcon.icns"]
try! iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "✓ Resources/AppIcon.icns" : "iconutil failed")
