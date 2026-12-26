import AppKit
import UniformTypeIdentifiers

@main enum Checks {
    static func path(_ name: String) -> URL { URL(fileURLWithPath: ".build/" + name) }
    static func sample(_ ext: UTType = .png, orientation: Int = 1) -> URL {
        let ctx = CGContext(data: nil, width: 1800, height: 1200, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [RGB(255,0,0).color, RGB(0,255,0).color, RGB(0,0,255).color]
        for (i, color) in colors.enumerated() {
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: i * 600, y: 0, width: 600, height: 1200))
        }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 780, y: 800, width: 240, height: 240))
        let url = path("Color bands." + ext.preferredFilenameExtension!)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, ext.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
        return url
    }
    static func inspect(_ url: URL, _ sizes: [CGSize]) {
        let pdf = CGPDFDocument(url as CFURL)!
        precondition(pdf.numberOfPages == sizes.count)
        for (i, size) in sizes.enumerated() {
            let page = pdf.page(at: i+1)!
            let actual = page.getBoxRect(.mediaBox).size
            precondition(abs(size.width - actual.width) < 0.01 && abs(size.height - actual.height) < 0.01, "\(url) \(actual) vs \(size)")
        }
    }
    static func checkTrim(_ url: URL) {
        // A horizontal line through the middle should have 36 white points
        // on each side, leaving 7 inches of colored ink on this landscape PDF.
        let ctx = CGContext(data: nil, width: 576, height: 432, bitsPerComponent: 8,
                            bytesPerRow: 576*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let pdf = CGPDFDocument(url as CFURL)!
        ctx.drawPDFPage(pdf.page(at: 1)!)
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        func white(_ x: Int, _ y: Int) -> Bool {
            let offset = 4 * (576 * y + x)
            return min(p[offset],p[offset+1],p[offset+2]) > 245
        }
        precondition((0..<576).filter { !white($0, 216) }.count == 504)
        precondition((0..<432).filter { !white(288, $0) }.count == 360)
        precondition(!white(35, 20) || !white(36, 20))
    }

    @MainActor static func main() async throws {
        print("Detected DS620 queues:", Printer.scan().count)
        guard let driver = Driver(try String(contentsOf: path("DS620.ppd"), encoding: .utf8)) else { fatalError("DNP driver missing") }
        precondition(Driver("*ModelName: \"Other\"") == nil)
        precondition(driver.pages.count == 3)
        let photo = try Photo(url: sample())
        let portrait = try Photo(url: sample(.jpeg, orientation: 6))
        precondition(photo.pixels == CGSize(width: 1800, height: 1200) && photo.landscape)
        precondition(portrait.pixels == photo.pixels.swapped && !portrait.landscape && portrait.preview.width < portrait.preview.height)
        var count = 0
        for size in PrintSize.allCases {
            for roll in PrintSize.allCases {
                var config = Settings(size: size, roll: roll)
                let valid = size == roll || roll == .large
                precondition(config.compatible == valid)
                if !valid {
                    precondition((try? driver.job(config)) == nil)
                    continue
                }
                count += 1
                for quality in Quality.allCases {
                    for finish in Finish.allCases {
                        config.finish = finish; config.quality = quality; config.copies = 2
                        let options = try driver.job(config).options
                        precondition(options["PageSize"] == (size == .small ? "dnp6x4" : roll == .medium ? "dnp5x7" : "dnp6x8"))
                        precondition(options["copies"] == "2" && options["Cutter"] == "Normal" && options["sides"] == "one-sided")
                        precondition(options["Finish"] == finish.code && options["Resolution"] == quality.code)
                    }
                }
                let media = try driver.job(config).page
                let suffix = size.fileLabel + "-" + roll.fileLabel + ".pdf"
                let printer = path("print-" + suffix)
                let export = path("proof-" + suffix)
                let batch = [photo, portrait]
                try Document.write(batch, settings: config, driverPage: media, to: printer)
                try Document.verify(printer, count: 2)
                inspect(printer, [media,media])
                try Document.write(batch, settings: config, to: export)
                let paper = config.sheet.inches.scaled(72)
                inspect(export, [paper.swapped, paper])
                if config.needsTrim {
                    try checkCorner(export, driver, batch)
                    var centered = config
                    centered.trimPlacement = .centered
                    let other = path("centered-5x7.pdf")
                    try Document.write(batch, settings: centered, to: other)
                    checkTrim(other)
                }
                print("Passed", suffix, "driver page", media)
            }
        }
        precondition(count == 5)
        var edited = photo
        edited.turns = 1
        edited.orientation = .landscape
        edited.framing = .fit
        let fit = Layout(edited, Settings())
        precondition(fit.image.width < fit.frame.width && fit.travel == .zero && fit.image.height == fit.frame.height)
        edited.framing = .fill; edited.zoom = 2; edited.pan = CGPoint(x: -1, y: 1)
        let zoom = Layout(edited, Settings())
        precondition(zoom.offset.x == -zoom.travel.width && zoom.offset.y == zoom.travel.height)
        try colorChecks(driver, photo)
        try photoChecks()
        try await profileChecks(driver)
        print("All offline checks passed.")
    }
}
