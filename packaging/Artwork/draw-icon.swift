// Draws the provisional icon: a screen with the Command sign on it.
//
//   swift packaging/Artwork/draw-icon.swift packaging/Resources/icon.icns
import AppKit

func draw(pixels: Int) -> Data {
    let side = CGFloat(pixels)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(colorSpace: space, components: [red, green, blue, 1])!
    }
    let plate = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.1, dy: side * 0.1)
    context.addPath(CGPath(roundedRect: plate, cornerWidth: plate.width * 0.2, cornerHeight: plate.width * 0.2, transform: nil))
    context.clip()
    let gradient = CGGradient(
        colorsSpace: space, colors: [color(0.12, 0.30, 0.58), color(0.06, 0.13, 0.30)] as CFArray, locations: nil
    )!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: plate.maxY), end: CGPoint(x: 0, y: plate.minY), options: []
    )

    let unit = plate.width / 100
    func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: plate.minX + x * unit, y: plate.minY + y * unit, width: width * unit, height: height * unit)
    }
    context.setFillColor(color(0.93, 0.96, 1))
    context.addPath(CGPath(roundedRect: rect(17, 33, 66, 46), cornerWidth: 5 * unit, cornerHeight: 5 * unit, transform: nil))
    context.fillPath()
    context.fill([rect(45, 24, 10, 10), rect(33, 20, 34, 5)])

    // The Command sign: a square with a loop at each corner.
    context.setStrokeColor(color(0.10, 0.24, 0.48))
    context.setLineWidth(3.6 * unit)
    context.stroke(rect(44, 50, 12, 12))
    for (x, y) in [(36.0, 42.0), (56.0, 42.0), (36.0, 62.0), (56.0, 62.0)] {
        context.strokeEllipse(in: rect(x, y, 8, 8))
    }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

func chunk(_ type: String, _ body: Data) -> Data {
    withUnsafeBytes(of: UInt32(body.count + 8).bigEndian) { Data(type.utf8) + Data($0) + body }
}

// The types that hold a PNG. 16 and 32 points at @1x would need another
// encoding; macOS scales a larger one down for them.
let slots = [
    ("ic10", 1024), ("ic14", 512), ("ic09", 512), ("ic13", 256), ("ic08", 256),
    ("ic07", 128), ("ic12", 64), ("ic11", 32)
]
let images = slots.reduce(Data()) { $0 + chunk($1.0, draw(pixels: $1.1)) }
try chunk("icns", images).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
