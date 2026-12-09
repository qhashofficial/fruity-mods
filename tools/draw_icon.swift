// Draws Fruity Mods' icon artwork: a square jigsaw piece cut from a watermelon (a mod is a piece that slots into FL;
// the rind is the puzzle's flat edge), on a slate rounded square. It writes two drawings of the same piece: the full
// one, and a small-size cut with a larger piece, a thicker rind and fewer, bigger seeds, which tools/make_icon.m uses
// for the 16 and 32 px icons, where the full drawing's details blur away. Plain shapes only, so both stay sharp at
// every size. Each is a rounded square on a black background with no alpha, as make_icon wants.
// Usage: swift tools/draw_icon.swift assets/icon
import CoreGraphics
import Foundation
import ImageIO

let side = 1024.0
let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func gradient(_ from: UInt32, _ to: UInt32) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [rgb(from), rgb(to)] as CFArray, locations: [0, 1])!
}

// One drawing of the piece. Lengths are canvas pixels; a seed's place is a fraction of the body's side, from the
// body's bottom left corner, and its lean is in degrees.
struct Cut {
    var file: String
    var body: Double                    // the square body's side
    var corner: Double
    var knob: Double                    // a knob's radius
    var tabs: Double                    // where the side tabs sit: a fraction of the side, from the bottom
    var reach: Double                   // how far outside the edge a knob's centre sits
    var green: Double, pale: Double     // the rind's two bands, from the bottom edge up
    var seed: Double                    // a seed's width
    var seeds: [(u: Double, v: Double, lean: Double)]
    var center: CGPoint                 // where the middle of the piece's bounding box goes
    var gloss: Bool
    var shadow: (drop: Double, blur: Double)
}

// Where a knob meets the edge the corner is rounded like the body's own corners, so no sharp notch is left there.
let neck = 14.0

// The piece's outline, walked counter-clockwise from the bottom edge: flat rind below, knobs on the right and on
// top, a socket on the left. The knobs sit up and to the right, so the heavy body ends up low and to the left.
func outline(_ cut: Cut, origin o: CGPoint) -> CGPath {
    let s = cut.body, c = cut.corner, r = cut.knob, d = cut.reach
    let half = sqrt(pow(r + neck, 2) - pow(d - neck, 2)), turn = atan2(d - neck, half)
    let p = CGMutablePath()
    // A tab centred at `at` on an edge walked towards `heading`. Drawn as it stands it bulges into the body (a
    // socket); mirrored across the edge it is a knob, so a neighbouring piece's knob would fit the socket exactly.
    func tab(at: CGPoint, heading: Double, knob: Bool) {
        var t = CGAffineTransform(translationX: o.x + at.x, y: o.y + at.y).rotated(by: heading)
        if knob { t = t.scaledBy(x: 1, y: -1) }
        p.addArc(center: CGPoint(x: -half, y: neck), radius: neck, startAngle: -.pi / 2, endAngle: turn, clockwise: false, transform: t)
        p.addArc(center: CGPoint(x: 0, y: d), radius: r, startAngle: .pi + turn, endAngle: -turn, clockwise: true, transform: t)
        p.addArc(center: CGPoint(x: half, y: neck), radius: neck, startAngle: .pi - turn, endAngle: -.pi / 2, clockwise: false, transform: t)
    }
    func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: o.x + x, y: o.y + y) }
    p.move(to: at(c, 0))
    p.addArc(tangent1End: at(s, 0), tangent2End: at(s, c), radius: c)
    tab(at: CGPoint(x: s, y: cut.tabs * s), heading: .pi / 2, knob: true)
    p.addArc(tangent1End: at(s, s), tangent2End: at(s - c, s), radius: c)
    tab(at: CGPoint(x: s / 2, y: s), heading: .pi, knob: true)
    p.addArc(tangent1End: at(0, s), tangent2End: at(0, s - c), radius: c)
    tab(at: CGPoint(x: 0, y: cut.tabs * s), heading: 1.5 * .pi, knob: false)
    p.addArc(tangent1End: at(0, 0), tangent2End: at(c, 0), radius: c)
    p.closeSubpath()
    return p
}

// A seed: a drop with its point up, `width` wide, centred on the origin.
func seed(_ width: Double) -> CGPath {
    let r = width / 2, top = width * 0.72, low = -width * 0.2  // `low` is the round end's centre
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 0, y: top))
    p.addCurve(to: CGPoint(x: r, y: low), control1: CGPoint(x: r * 0.6, y: top * 0.45), control2: CGPoint(x: r, y: low + r * 0.7))
    p.addArc(center: CGPoint(x: 0, y: low), radius: r, startAngle: 0, endAngle: .pi, clockwise: true)
    p.addCurve(to: CGPoint(x: 0, y: top), control1: CGPoint(x: -r, y: low + r * 0.7), control2: CGPoint(x: -r * 0.6, y: top * 0.45))
    p.closeSubpath()
    return p
}

func draw(_ cut: Cut) {
    // CG coordinates: origin bottom left. No alpha: make_icon finds the square against plain black.
    let c = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(rgb(0x000000))
    c.fill(CGRect(x: 0, y: 0, width: side, height: side))

    // The tile: slate like FL's own tile, but darker and bluer, so the two sit together without being confused.
    let tile = CGRect(x: 60, y: 60, width: side - 120, height: side - 120)
    c.saveGState()
    c.addPath(CGPath(roundedRect: tile, cornerWidth: 200, cornerHeight: 200, transform: nil))
    c.clip()
    c.drawLinearGradient(gradient(0x484B57, 0x2A2C34), start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
    c.restoreGState()

    let box = cut.body + cut.reach + cut.knob  // the bounding box is square: one knob beyond the body each way
    let o = CGPoint(x: cut.center.x - box / 2, y: cut.center.y - box / 2)
    let shape = outline(cut, origin: o)

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -cut.shadow.drop), blur: cut.shadow.blur, color: rgb(0x000000, 0.5))
    c.setFillColor(rgb(0xF02B48))
    c.addPath(shape)
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(shape)
    c.clip()
    let rind = cut.green + cut.pale
    c.drawLinearGradient(gradient(0xFF6276, 0xF02B48), start: CGPoint(x: 0, y: o.y + box), end: CGPoint(x: 0, y: o.y + rind),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.setFillColor(rgb(0xF3FBD8))
    c.fill(CGRect(x: o.x, y: o.y, width: cut.body, height: rind))
    c.saveGState()
    c.clip(to: CGRect(x: o.x, y: o.y, width: cut.body, height: cut.green))
    c.drawLinearGradient(gradient(0x2CC36B, 0x0F8F47), start: CGPoint(x: 0, y: o.y + cut.green), end: CGPoint(x: 0, y: o.y), options: [])
    c.restoreGState()

    c.setFillColor(rgb(0x2B1218))
    for s in cut.seeds {
        var t = CGAffineTransform(translationX: o.x + s.u * cut.body, y: o.y + s.v * cut.body).rotated(by: s.lean * .pi / 180)
        c.addPath(seed(cut.seed).copy(using: &t)!)
    }
    c.fillPath()

    if cut.gloss {  // two soft highlights, top left: the piece reads as a glossy object, like FL's fruit
        let s = cut.body
        c.setFillColor(rgb(0xFFFFFF, 0.3))
        let pill = CGRect(x: o.x + 0.07 * s, y: o.y + 0.885 * s, width: 0.23 * s, height: 0.056 * s)
        c.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        let tip = CGPoint(x: o.x + s / 2 - 0.28 * cut.knob, y: o.y + s + cut.reach + 0.36 * cut.knob)
        c.addEllipse(in: CGRect(x: tip.x - 0.37 * cut.knob, y: tip.y - 0.19 * cut.knob, width: 0.74 * cut.knob, height: 0.38 * cut.knob))
        c.fillPath()
    }
    c.restoreGState()

    let path = (folder as NSString).appendingPathComponent(cut.file)
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("can't write \(path)") }
    print(path)
}

// The full drawing. Its bounding box sits a little up and right of the tile's centre, because the body, the heavy
// part, is the box's lower left.
draw(Cut(file: "fruity-mods-source.png", body: 524, corner: 64, knob: 90, tabs: 0.5, reach: 70, green: 90, pale: 34, seed: 56,
         seeds: [(0.32, 0.80, 14), (0.70, 0.82, -10), (0.52, 0.56, 4), (0.79, 0.41, -14), (0.43, 0.35, 10)],
         center: CGPoint(x: 520, y: 526), gloss: true, shadow: (18, 30)))

// The small-size cut: at 16 px a canvas pixel is 1/64 of an icon pixel, so the piece fills more of the tile, the
// knobs and both rind bands are wide enough to keep a pixel of their own, and three large seeds replace five. The
// side tabs sit higher, clear of the taller rind, so the pale band stays one unbroken line.
draw(Cut(file: "fruity-mods-source-small.png", body: 570, corner: 84, knob: 112, tabs: 0.57, reach: 66, green: 137, pale: 63, seed: 86,
         seeds: [(0.42, 0.83, 12), (0.75, 0.74, -10), (0.57, 0.50, 4)],
         center: CGPoint(x: 518, y: 520), gloss: false, shadow: (12, 18)))
