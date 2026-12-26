import AppKit
import CoreText
import UniformTypeIdentifiers

// Variants share one source URL, crop and ICC profile. Only the chosen
// rendering is committed to the selected photo in the batch.
struct Comparison {
    let plain: Photo
    let basis: Photo
    let second: Photo
    let labels: [String]
    let recommended: PhotoAdjustment
    private static func original(_ photo: Photo) throws -> Photo {
        if !photo.cameraJPEG && photo.adjustment == .init() { return photo }
        return try photo.version(camera: false)
    }

    // Compare Prints and the batch profile use the same source and exposure
    // calculation. Batch imports don't need to render the other two proofs.
    private static func automaticC(_ photo: Photo) throws -> (Photo, PhotoAdjustment) {
        let base: Photo
        if photo.isRaw, let camera = try? photo.version(camera: true) {
            base = camera
        } else {
            base = try original(photo)
        }
        let auto = try PhotoAdjustment.automatic(base.preview)
        return (base, auto == .init() ? .natural : auto)
    }

    static func applyingC(to photo: Photo) throws -> Photo {
        if photo.usesProfileC { return photo }
        let (base, edits) = try automaticC(photo)
        var result = try base.adjusted(edits)
        result.usesProfileC = true
        return result
    }

    init(_ photo: Photo) throws {
        let original = try Self.original(photo)
        plain = original
        (basis, recommended) = try Self.automaticC(original)
        if basis.cameraJPEG {
            second = basis
            labels = ["A   macOS RAW", "B   Camera JPEG", "C   Camera + custom"]
        } else {
            second = try original.adjusted(.natural)
            labels = ["A   Original", "B   Natural", "C   Custom"]
        }
    }

    static func adjustBatch(_ photos: [Photo]) throws -> [Photo] {
        try photos.map { photo in
            try autoreleasepool {
                // Preserve any hand-selected rendering or correction.
                guard !photo.cameraJPEG && photo.adjustment == PhotoAdjustment(),
                      try PhotoAdjustment.automatic(photo.preview) != PhotoAdjustment() else { return photo }
                let base = photo.isRaw ? ((try? photo.version(camera: true)) ?? photo) : photo
                let tuning = try PhotoAdjustment.automatic(base.preview)
                return try base.adjusted(tuning)
            }
        }
    }
    func photos(_ edits: PhotoAdjustment) throws -> [Photo] {
        [plain, second, try basis.adjusted(edits)]
    }
    // Render three small proofs on a single sheet. The selected printer
    // transform will be applied once by the regular photo print path.
    func sheet(_ edits: PhotoAdjustment, _ settings: Settings) throws -> CGImage {
        let variants = try photos(edits)
        let verticalSheet = plain.landscape
        var config = ColorChart.settings(for: settings)
        config.color = nil
        let paper = (verticalSheet ? config.size.inches : config.size.inches.swapped).scaled(300)
        let ctx = try ColorEngine.canvas(width: Int(paper.width), height: Int(paper.height))
        ctx.setFillColor(RGB(255).color); ctx.fill(CGRect(origin: .zero, size: paper))
        func caption(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, maxWidth: CGFloat, bold: Bool = false) {
            let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue") as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: RGB(bold ? 22 : 48).color
            ]))
            let width = CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.scaleBy(x: min(1, maxWidth/max(1,width)), y: 1)
            ctx.textMatrix = .identity; ctx.textPosition = CGPoint(x: -width/2, y: 0)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        let info = settings.color.map { $0.name } ?? "Printer default"
        let name = plain.url.lastPathComponent
        caption("\(name)    /    \(info)    /    \(settings.finish.rawValue)    /    \(settings.quality.rawValue)",
                x: paper.width/2, y: paper.height-78, size: 34, maxWidth: paper.width-130, bold: true)
        if let t = settings.color?.tone {
            caption("ICC     Midtones \(t.midtones)     Shadows \(t.shadows)     Red \(t.red)     Green \(t.green)     Blue \(t.blue)",
                    x: paper.width/2, y: paper.height-118, size: 27, maxWidth: paper.width-130)
        }
        let gutter: CGFloat = 24
        let slot = verticalSheet ? CGSize(width: paper.width - 120, height: (paper.height - 310)/3) :
            CGSize(width: (paper.width - 164)/3, height: paper.height - 244)
        let cell = plain.orient(config.size.inches).contained(in: CGSize(width: slot.width, height: slot.height-112))
        for (index, variant) in variants.enumerated() {
            let i = CGFloat(index)-1
            let x = paper.width/2 + (verticalSheet ? 0 : i*(slot.width+gutter))
            let y = paper.height/2 + (verticalSheet ? -i*(slot.height+gutter) : 0) + 17
            ctx.saveGState()
            ctx.translateBy(x: x-cell.width/2, y: y-cell.height/2)
            let layout = Layout(variant, config)
            layout.draw(ctx, photo: variant, source: variant.preview, page: cell, units: cell.width/layout.paper.width)
            caption(labels[index], x: cell.width/2, y: -42, size: 35, maxWidth: slot.width-8, bold: true)
            let adjustment = variant.adjustment
            let detail = adjustment == PhotoAdjustment() ? "No extra adjustments" :
                "Shadows \(adjustment.shadows)    Contrast \(adjustment.contrast)"
            caption(detail, x: cell.width/2, y: -79, size: 27, maxWidth: slot.width-8)
            if adjustment != PhotoAdjustment() {
                caption("Vibrance \(adjustment.vibrance)    Yellow \(adjustment.yellow)", x: cell.width/2, y: -112, size: 27, maxWidth: slot.width-8)
            }
            ctx.restoreGState()
        }
        guard let image = ctx.makeImage() else { throw PrintError("Couldn’t prepare the comparison.") }
        return image
    }

    func send(_ edits: PhotoAdjustment, _ settings: Settings, _ printer: Printer) throws -> Int32 {
        let image = try sheet(edits, settings)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw PrintError("Couldn’t prepare a test sheet.")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw PrintError("Couldn’t save a test sheet.") }
        var test = try Photo(url: url)
        test.framing = .fit
        return try printer.send([test], settings: ColorChart.settings(for: settings))
    }
}
