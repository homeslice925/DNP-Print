import AppKit
import UniformTypeIdentifiers
// Draw the app badge at each target resolution.
for size in [16, 32, 128, 256, 512] {
    for retina in [1, 2] {
        let pixels = size * retina
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let s = CGFloat(pixels)/1024
        context.scaleBy(x: s, y: s)
        func box(_ rect: CGRect, _ radius: CGFloat, _ color: CGColor) {
            context.setFillColor(color)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
            CGColor(red: r, green: g, blue: b, alpha: 1)
        }
        let black = rgb(0.06,0.1,0.15), mint = rgb(0.40,0.9,0.79)
        context.setShadow(offset: CGSize(width: 0, height: -13), blur: 23, color: CGColor(gray: 0, alpha: 0.32))
        box(CGRect(x: 92, y: 92, width: 840, height: 840), 190, black)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.translateBy(x: 512, y: 512)
        context.rotate(by: 0.19)
        box(CGRect(x: -304, y: -172, width: 535, height: 431), 36, mint)
        context.rotate(by: -0.31)
        context.setShadow(offset: CGSize(width: -6, height: 6), blur: 28, color: CGColor(gray: 0, alpha: 0.42))
        box(CGRect(x: -234, y: -249, width: 539, height: 428), 33, rgb(1,0.98,0.92))
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.addPath(CGPath(roundedRect: CGRect(x: -202, y: -176, width: 475, height: 322), cornerWidth: 13, cornerHeight: 13, transform: nil))
        context.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors:
            [rgb(0.29,0.53,0.73), rgb(1,0.55,0.43),rgb(1,0.80,0.49)] as CFArray, locations: [0,0.58,1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 146), end: CGPoint(x: 0, y: -100), options: .drawsAfterEndLocation)
        context.setFillColor(rgb(1,0.89,0.62))
        context.fillEllipse(in: CGRect(x: 67, y: -49, width: 120, height: 120))
        func ridge(_ pts: [(Int,Int)], _ color: CGColor) {
            context.setFillColor(color)
            context.move(to: CGPoint(x: -210, y: -200))
            for (x,y) in pts { context.addLine(to: CGPoint(x: x, y: y)) }
            context.addLine(to: CGPoint(x: 280, y: -200)); context.closePath(); context.fillPath()
        }
        ridge([(-210,0),(-130,-40),(-44,28),(40,-56),(130,-10),(185,-45),(280,10)],rgb(0.26,0.31,0.5))
        ridge([(-210,42),(-134,-10),(-86,0),(64,-96),(160,-66),(280,14)],rgb(0.08,0.29,0.34))
        ridge([(-210,-74),(-90,-65),(25,-128),(150,-90),(280,-50)],black)
        let suffix = retina == 2 ? "@2x" : ""
        let path = ".build/AppIcon.iconset/icon_\(size)x\(size)\(suffix).png"
        let output = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(output))
    }
}
