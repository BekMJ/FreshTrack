import AppKit

let S: CGFloat = 1024
// Opaque RGB (no alpha): App Store-style icons must not be transparent.
let g = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)

func hex(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
}
let ink = hex(0x17201B), mustard = hex(0xE8B931), celery = hex(0xEEF0EA)

// Background: ink with a soft lift toward the top.
let bg = NSGradient(starting: hex(0x22302A), ending: ink)!
bg.draw(in: NSRect(x: 0, y: 0, width: S, height: S), angle: -90)

// Tag, rotated, centered.
g.saveGState()
g.translateBy(x: S / 2 - 22, y: S / 2 + 8); g.scaleBy(x: 0.9, y: 0.9)
g.rotate(by: -0.42)

let w: CGFloat = 640, h: CGFloat = 420, point: CGFloat = 150, r: CGFloat = 54
let left = -w / 2 - point / 2, right = w / 2 - point / 2 + point
let body = CGRect(x: left + point, y: -h / 2, width: w, height: h)
let tag = CGMutablePath()
// Pointed end on the left, rounded corners elsewhere.
tag.move(to: CGPoint(x: left + 18, y: 18))
tag.addLine(to: CGPoint(x: body.minX, y: body.maxY - 4))
tag.addArc(tangent1End: CGPoint(x: body.minX + 6, y: body.maxY), tangent2End: CGPoint(x: body.maxX, y: body.maxY), radius: 22)
tag.addArc(tangent1End: CGPoint(x: body.maxX, y: body.maxY), tangent2End: CGPoint(x: body.maxX, y: body.minY), radius: r)
tag.addArc(tangent1End: CGPoint(x: body.maxX, y: body.minY), tangent2End: CGPoint(x: body.minX, y: body.minY), radius: r)
tag.addArc(tangent1End: CGPoint(x: body.minX + 6, y: body.minY), tangent2End: CGPoint(x: left, y: 0), radius: 22)
tag.addLine(to: CGPoint(x: left + 18, y: -18))
tag.addArc(tangent1End: CGPoint(x: left, y: 0), tangent2End: CGPoint(x: left + 18, y: 18), radius: 20)
tag.closeSubpath()
_ = right

// Shadow under the tag.
g.saveGState()
g.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: NSColor.black.withAlphaComponent(0.45).cgColor)
g.addPath(tag); g.setFillColor(mustard.cgColor); g.fillPath()
g.restoreGState()

// Hole near the point, with a celery ring.
let holeC = CGPoint(x: body.minX + 34, y: 0)
g.setFillColor(celery.cgColor)
g.fillEllipse(in: CGRect(x: holeC.x - 40, y: holeC.y - 40, width: 80, height: 80))
g.setFillColor(ink.cgColor)
g.fillEllipse(in: CGRect(x: holeC.x - 26, y: holeC.y - 26, width: 52, height: 52))

// Leaf on the tag, counter-rotated a little so it sits naturally.
let cfg = NSImage.SymbolConfiguration(pointSize: 300, weight: .bold)
if let leaf = NSImage(systemSymbolName: "leaf.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let tinted = NSImage(size: leaf.size, flipped: false) { rect in
        leaf.draw(in: rect); ink.set(); rect.fill(using: .sourceAtop); return true
    }
    let lw: CGFloat = 320, lh = lw * leaf.size.height / leaf.size.width
    let cx = body.midX + 40
    g.saveGState()
    g.translateBy(x: cx, y: 0); g.rotate(by: 0.42)
    tinted.draw(in: NSRect(x: -lw / 2, y: -lh / 2, width: lw, height: lh))
    g.restoreGState()
}
g.restoreGState()

NSGraphicsContext.restoreGraphicsState()
let rep = NSBitmapImageRep(cgImage: g.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "AppIcon.png"))
