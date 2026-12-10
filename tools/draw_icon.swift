// Draws Fruity Mods' icon artwork: a kiwi slice seen straight on, with one piece cut out of it and lifted away (a
// mod is a piece that slots into FL), on a near-black rounded square. It writes two drawings of the same slice: the
// full one, and a small-size cut with a thicker skin, a shallower eight-pointed core, fewer and bigger seeds and a
// wider piece lifted further, which tools/make_icon.m uses for the 16 and 32 px icons, where the full drawing's
// details blur away. Flat shapes only, so both stay sharp at every size. Each is a rounded square on a black
// background with no alpha, as make_icon wants.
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

// One drawing of the slice. Lengths are canvas pixels from the slice's centre.
struct Cut {
    var file: String
    var center: CGPoint                 // the slice's centre: low and left, so slice and lifted piece sit centred together
    var radius: Double                  // the slice, skin included
    var flesh: Double                   // where the skin ends and the flesh begins
    var points: Int                     // the core's points; a seed sits between every two
    var tip: Double, valley: Double     // the core is a star: its points reach `tip`, between them it stays at `valley`
    var seedAt: Double                  // the seeds' distance from the centre
    var seed: CGSize                    // a seed: its length along the radius, and its width
    var piece: Double                   // half the angle, in degrees, of the piece cut out
    var lift: Double                    // how far out the piece is lifted
    var shadow: (drop: Double, blur: Double)
}

// The piece points up and to the right, in degrees counter-clockwise from the right. It is centred on a seed and
// wide enough to hold the two points of the core beside that seed whole, so both cuts run through plain flesh.
let pieceAt = 54.0

func draw(_ cut: Cut) {
    // CG coordinates: origin bottom left. No alpha: make_icon finds the square against plain black.
    let c = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(rgb(0x000000))
    c.fill(CGRect(x: 0, y: 0, width: side, height: side))

    // The tile: a cool charcoal, far darker than FL's grey tile, so the green carries the icon.
    let tile = CGRect(x: 60, y: 60, width: side - 120, height: side - 120)
    c.saveGState()
    c.addPath(CGPath(roundedRect: tile, cornerWidth: 200, cornerHeight: 200, transform: nil))
    c.clip()
    let ground = CGGradient(colorsSpace: space, colors: [rgb(0x2C3038), rgb(0x14161A)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(ground, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
    c.restoreGState()

    let step = 2 * Double.pi / Double(cut.points), at = pieceAt * .pi / 180, half = cut.piece * .pi / 180

    // The whole slice round `o`: skin, flesh, the core and its seeds. The caller clips it to the part it wants.
    func slice(round o: CGPoint) {
        func point(_ r: Double, _ a: Double) -> CGPoint { CGPoint(x: o.x + r * cos(a), y: o.y + r * sin(a)) }
        func disc(_ r: Double) -> CGRect { CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r) }
        c.setFillColor(rgb(0x637B29))
        c.fillEllipse(in: disc(cut.radius))
        c.setFillColor(rgb(0x7FCB2A))
        c.fillEllipse(in: disc(cut.flesh))

        // The core: valleys where the seeds are, points between them. The round stroke softens the star's corners.
        let star = CGMutablePath()
        for i in 0..<(2 * cut.points) {
            let p = point(i % 2 == 0 ? cut.valley : cut.tip, at + Double(i) * step / 2)
            if i == 0 { star.move(to: p) } else { star.addLine(to: p) }
        }
        star.closeSubpath()
        c.setFillColor(rgb(0xF4F6CC))
        c.setStrokeColor(rgb(0xF4F6CC))
        c.setLineWidth(cut.radius * 0.06)
        c.setLineJoin(.round)
        c.addPath(star)
        c.drawPath(using: .fillStroke)

        // A seed between every two points. Never twelve: a ring of twelve marks is a dial.
        c.setFillColor(rgb(0x171A16))
        for k in 0..<cut.points {
            var t = CGAffineTransform(translationX: o.x, y: o.y).rotated(by: at + Double(k) * step)
            let seed = CGRect(x: cut.seedAt - cut.seed.width / 2, y: -cut.seed.height / 2, width: cut.seed.width, height: cut.seed.height)
            c.addPath(CGPath(ellipseIn: seed, transform: &t))
        }
        c.fillPath()
    }

    // The piece's outline when the slice is round `o`; `rest` gives everything but the piece instead.
    func sector(round o: CGPoint, rest: Bool = false) -> CGPath {
        let p = CGMutablePath()
        p.move(to: o)
        if rest {
            p.addArc(center: o, radius: cut.radius, startAngle: at + half, endAngle: at - half + 2 * .pi, clockwise: false)
        } else {
            p.addArc(center: o, radius: cut.radius, startAngle: at - half, endAngle: at + half, clockwise: false)
        }
        p.closeSubpath()
        return p
    }

    // The slice with the piece's place empty: the tile shows through, right to the centre.
    c.saveGState()
    c.addPath(sector(round: cut.center, rest: true))
    c.clip()
    slice(round: cut.center)
    c.restoreGState()

    // The piece, moved out along its own middle line, so both gaps beside it are equally wide; a soft shadow
    // under it says it is lifted, not broken off.
    let out = CGPoint(x: cut.center.x + cut.lift * cos(at), y: cut.center.y + cut.lift * sin(at))
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -cut.shadow.drop), blur: cut.shadow.blur, color: rgb(0x000000, 0.55))
    c.setFillColor(rgb(0x637B29))
    c.addPath(sector(round: out))
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(sector(round: out))
    c.clip()
    slice(round: out)
    c.restoreGState()

    let path = (folder as NSString).appendingPathComponent(cut.file)
    let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("can't write \(path)") }
    print(path)
}

// The full drawing: ten points and ten seeds; the piece takes one seed and two points with it.
draw(Cut(file: "fruity-mods-source.png", center: CGPoint(x: 495, y: 468), radius: 315, flesh: 271, points: 10, tip: 182,
         valley: 87, seedAt: 184, seed: CGSize(width: 61, height: 29), piece: 25, lift: 125, shadow: (14, 28)))

// The small-size cut: at 16 px a canvas pixel is 1/64 of an icon pixel, so the skin is a full pixel wide, the seeds
// are fewer and larger, and the piece is wider and lifted further, which keeps the gap beside it a pixel wide. The
// core has eight shallow points: with six it would be a hexagram, a symbol with a meaning of its own.
draw(Cut(file: "fruity-mods-source-small.png", center: CGPoint(x: 480, y: 454), radius: 290, flesh: 232, points: 8, tip: 173,
         valley: 105, seedAt: 178, seed: CGSize(width: 76, height: 40), piece: 30, lift: 150, shadow: (10, 16)))
