import AppKit
import ImageIO
import UniformTypeIdentifiers

struct PrintError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum PrintSize: String, CaseIterable, Identifiable {
    case small = "4 × 6", medium = "5 × 7", large = "6 × 8"
    var id: Self { self }
    var inches: CGSize {
        switch self {
        case .small: return CGSize(width: 4, height: 6)
        case .medium: return CGSize(width: 5, height: 7)
        case .large: return CGSize(width: 6, height: 8)
        }
    }
    var fileLabel: String { rawValue.replacingOccurrences(of: " × ", with: "x") }
}
enum Orientation: String, CaseIterable {
    case auto = "Auto", portrait = "Portrait", landscape = "Landscape"
}
enum Framing: String, CaseIterable {
    case fill = "Fill", fit = "Fit"
}
enum TrimPlacement: String, CaseIterable {
    case corner = "Corner · 2 cuts", centered = "Center · 4 cuts"
}
extension CGSize {
    var swapped: CGSize { CGSize(width: height, height: width) }
    var landscape: Bool { width > height }
    func scaled(_ scale: CGFloat) -> CGSize { CGSize(width: width * scale, height: height * scale) }
    func contained(in box: CGSize) -> CGSize {
        scaled(min(box.width / width, box.height / height))
    }
    var centered: CGRect { CGRect(x: -width/2, y: -height/2, width: width, height: height) }
}

struct Settings {
    var color: ColorPlan? = nil
    var size = PrintSize.small
    var roll = PrintSize.small
    var copies = 1
    var finish = Finish.glossy
    var quality = Quality.standard
    var trimPlacement = TrimPlacement.corner
    var needsTrim: Bool { size == .medium && roll == .large }
    var sheet: PrintSize { needsTrim ? .large : size }
    var compatible: Bool { roll == sheet || (roll == .large && sheet == .small) }
    var guidance: String {
        if !compatible {
            if size == .small { return "Select a loaded 4 × 6 or 6 × 8 roll for this size." }
            if size == .medium { return "Load and select 6 × 8, then trim the print to 5 × 7." }
            return "Load 6 × 8 paper and ribbon, then update the roll above."
        }
        if needsTrim {
            return trimPlacement == .corner
                ? "Trim 1 inch from the right and bottom with the photo upright."
                : "Trim all four edges at the corner marks for a 5 × 7 print."
        }
        if roll == .large && size == .small { return "The DS620A cuts 4 × 6 prints from this roll." }
        return "Prints directly on the selected roll."
    }
}

struct Photo: Identifiable {
    let id = UUID()
    let url: URL
    private(set) var preview: CGImage
    private(set) var pixels: CGSize
    private(set) var cameraJPEG = false
    private(set) var adjustment = PhotoAdjustment()
    var usesProfileC = false
    var isRaw: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true }
    var treatment: String {
        let source = cameraJPEG ? "Camera JPEG" : isRaw ? "macOS RAW" : "Original"
        return adjustment == PhotoAdjustment() ? source : source + " + color"
    }
    let modificationDate: Date?
    var turns = 0
    var orientation = Orientation.auto
    var framing = Framing.fill
    var zoom: CGFloat = 1
    // Fractions of the available travel on each side of the center.
    var pan = CGPoint.zero
    var rotated: CGSize { turns % 2 == 0 ? pixels : pixels.swapped }
    var landscape: Bool { orientation == .auto ? rotated.landscape : orientation == .landscape }
    func orient(_ size: CGSize) -> CGSize { size.landscape == landscape ? size : size.swapped }
    mutating func center() { pan = .zero; zoom = 1 }

    func original() throws -> CGImage {
        let source = try Photo.read(url, maxSize: 8192, camera: cameraJPEG)
        let current = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard (cameraJPEG ? CGSize(width:source.image.width,height:source.image.height) : source.size) == pixels, current == modificationDate else {
            throw PrintError("\(url.lastPathComponent) changed. Remove it and add it again.")
        }
        return try adjustment.apply(source.image)
    }

    // Start every version from the source. Repeated edits never compound.
    func version(camera: Bool, adjustment: PhotoAdjustment = .init()) throws -> Photo {
        var result = self
        if camera {
            guard isRaw else { throw PrintError("This photo has no camera JPEG.") }
            let full = try Self.read(url, maxSize: 8192, camera: true).image
            guard min(full.width, full.height) >= 1200 else {
                throw PrintError("The embedded preview is too small to print.")
            }
            result.pixels = CGSize(width: full.width, height: full.height)
        }
        let data = try Self.read(url, maxSize: 1280, camera: camera)
        if !camera { result.pixels = data.size }
        result.cameraJPEG = camera
        result.usesProfileC = false
        result.preview = data.image
        result.adjustment = PhotoAdjustment()
        return try result.adjusted(adjustment)
    }

    func adjusted(_ edits: PhotoAdjustment) throws -> Photo {
        guard adjustment == PhotoAdjustment() else { return try version(camera: cameraJPEG, adjustment: edits) }
        var result = self
        result.adjustment = edits
        result.preview = try edits.apply(preview)
        return result
    }

    init(url: URL) throws {
        self.url = url
        modificationDate = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let data = try Self.read(url, maxSize: 1280)
        preview = data.image
        pixels = data.size
    }
    static func read(_ url: URL, maxSize: Int, camera: Bool = false) throws -> (image: CGImage, size: CGSize) {
        let error = PrintError("Couldn’t read \(url.lastPathComponent). Check that the original photo is available.")
        guard url.isFileURL, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(src), UTType(type as String)?.conforms(to: .image) == true,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString:Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
              w > 0, h > 0 else { throw error }
        let size = CGSize(width: w, height: h)
        let swapped = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: !camera,
                       kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: maxSize] as [CFString:Any]
        if camera && maxSize > 1280 {
            // Prime ImageIO's embedded preview path before asking for its
            // full size. CR2 mRAW otherwise caps it at the RAW dimensions.
            var first = options
            first[kCGImageSourceThumbnailMaxPixelSize] = 1280
            _ = CGImageSourceCreateThumbnailAtIndex(src, 0, first as CFDictionary)
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { throw error }
        return (image, swapped ? size.swapped : size)
    }
}

// All preview and print geometry uses inches, with the paper center as the origin.
struct Layout {
    let paper: CGSize
    let frame: CGSize
    let image: CGSize
    let travel: CGSize
    let offset: CGPoint
    let ppi: Int
    let trim: TrimPlacement?

    init(_ photo: Photo, _ settings: Settings) {
        paper = photo.orient(settings.sheet.inches)
        frame = photo.orient(settings.size.inches)
        trim = settings.needsTrim ? settings.trimPlacement : nil
        let r = photo.rotated
        let x = frame.width/r.width, y = frame.height/r.height
        let scale = photo.framing == .fill ? max(x, y) * photo.zoom : min(x, y)
        image = r.scaled(scale)
        ppi = Int((1/scale).rounded())
        travel = photo.framing == .fit ? .zero : CGSize(width: max(0, (image.width - frame.width)/2),
                                                      height: max(0, (image.height - frame.height)/2))
        offset = CGPoint(x: photo.pan.x * travel.width, y: photo.pan.y * travel.height)
    }

    // Core Graphics uses a bottom-left origin. The driver may use landscape media
    // even for a portrait photograph, or add a small area for borderless overprint.
    func draw(_ ctx: CGContext, photo: Photo, source: CGImage, page: CGSize, units: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: page))
        ctx.translateBy(x: page.width/2, y: page.height/2)
        let rotateSheet = page.landscape != paper.landscape
        if rotateSheet { ctx.rotate(by: .pi/2) }
        let visible = (rotateSheet ? page.swapped : page).scaled(1/units)
        ctx.scaleBy(x: units, y: units)
        // Position relative to the finished sheet, not the larger driver page.
        // After rotation, top left is always the corner in the upright preview.
        if trim == .corner {
            ctx.translateBy(x: (frame.width - paper.width)/2, y: (paper.height - frame.height)/2)
        }
        func drawFrame(mirrorX: Bool = false, mirrorY: Bool = false) {
            ctx.saveGState()
            defer { ctx.restoreGState() }
            if mirrorX { ctx.translateBy(x: -frame.width, y: 0); ctx.scaleBy(x: -1, y: 1) }
            if mirrorY { ctx.translateBy(x: 0, y: frame.height); ctx.scaleBy(x: 1, y: -1) }
            if trim == nil && photo.framing == .fill {
                let bleed = max(1, visible.width/frame.width, visible.height/frame.height)
                ctx.scaleBy(x: bleed, y: bleed)
            }
            ctx.clip(to: frame.centered)
            ctx.translateBy(x: offset.x, y: offset.y)
            ctx.rotate(by: -CGFloat(photo.turns) * .pi/2)
            ctx.interpolationQuality = .high
            ctx.draw(source, in: (photo.turns % 2 == 0 ? image : image.swapped).centered)
        }
        drawFrame()
        if trim == .corner {
            // Reflect only into the printer's overscan. The entire nominal
            // 5 × 7 crop stays at the same scale as the preview and PDF.
            let left = visible.width > paper.width + 0.001
            let top = visible.height > paper.height + 0.001
            if left { drawFrame(mirrorX: true) }
            if top { drawFrame(mirrorY: true) }
            if left && top { drawFrame(mirrorX: true, mirrorY: true) }

            // Place both guides entirely on the discarded side of each cut.
            // Each extends past the intersection so either cut can go first.
            let box = frame.centered
            let thickness: CGFloat = 0.008
            ctx.setFillColor(CGColor(gray: 0.42, alpha: 1))
            ctx.fill(CGRect(x: box.maxX, y: box.minY - 0.32, width: thickness, height: frame.height + 0.32))
            ctx.fill(CGRect(x: box.minX, y: box.minY - thickness, width: frame.width + 0.32, height: thickness))
        } else if trim == .centered {
            ctx.setLineWidth(0.009)
            ctx.setStrokeColor(CGColor(gray: 0.28, alpha: 1))
            for i: CGFloat in [-1, 1] {
                for j: CGFloat in [-1, 1] {
                    let x = i * frame.width/2, y = j * frame.height/2
                    ctx.move(to: CGPoint(x: x + i * 0.05, y: y))
                    ctx.addLine(to: CGPoint(x: x + i * 0.31, y: y))
                    ctx.move(to: CGPoint(x: x, y: y + j * 0.05))
                    ctx.addLine(to: CGPoint(x: x, y: y + j * 0.31))
                }
            }
            ctx.strokePath()
        }
    }
}

enum Document {
    static func write(_ photos: [Photo], settings: Settings, driverPage: CGSize? = nil, to file: URL) throws {
        guard !photos.isEmpty else { throw PrintError("Add at least one photo.") }
        var box = CGRect(origin: .zero, size: driverPage ?? settings.sheet.inches.scaled(72))
        guard let ctx = CGContext(file as CFURL, mediaBox: &box, nil) else { throw PrintError("Couldn’t create the print file.") }
        defer { ctx.closePDF() }
        let proof = try settings.color.map { try ColorEngine($0) }
        for photo in photos {
            try autoreleasepool {
                let layout = Layout(photo, settings)
                let original = try photo.original()
                let source = try proof?.proof(original) ?? original
                var bounds = CGRect(origin: .zero, size: driverPage ?? layout.paper.scaled(72))
                ctx.beginPage(mediaBox: &bounds)
                layout.draw(ctx, photo: photo, source: source, page: bounds.size, units: 72)
                ctx.endPage()
            }
        }
    }

    static func verify(_ url: URL, count: Int) throws {
        guard let pdf = CGPDFDocument(url as CFURL), pdf.numberOfPages == count else {
            throw PrintError("Couldn’t verify the print file. Check free disk space and try again.")
        }
    }
}

struct PhotoAdjustment: Equatable {
    var vibrance = 0
    var contrast = 0
    var yellow = 0
    var shadows = 0
    static let rich = PhotoAdjustment(vibrance: 20, contrast: 10, yellow: 24)
    static let natural = PhotoAdjustment(vibrance: 12, contrast: 6)

    // Sample brightness over the image. Using both mean and upper-mid tones
    // keeps a few small highlights from masking an otherwise dark exposure.
    static func automatic(_ image: CGImage) throws -> PhotoAdjustment {
        let ctx = try ColorEngine.canvas(width: 96, height: 96)
        let rect = CGRect(x: 0, y: 0, width: 96, height: 96)
        ctx.setFillColor(RGB(255).color); ctx.fill(rect)
        ctx.draw(image, in: rect)
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var sum = 0, bins = [Int](repeating: 0, count: 256)
        for i in stride(from: 0, to: 96*96*4, by: 4) {
            let l = (54*Int(p[i]) + 183*Int(p[i+1]) + 19*Int(p[i+2])) >> 8
            sum += l; bins[l] += 1
        }
        var n = 0, p60 = 0
        for (level, count) in bins.enumerated() {
            n += count
            if n >= 5530 { p60 = level; break }
        }
        let mean = sum/(96*96)
        guard mean < 106, p60 < 130 else { return PhotoAdjustment() }
        let amount = min(32, max(5, (115-mean)/3 + max(0, 100-p60)/10))
        return PhotoAdjustment(vibrance: 15, contrast: 5, shadows: amount)
    }

    func apply(_ image: CGImage) throws -> CGImage {
        if self == PhotoAdjustment() { return image }
        let ctx = try ColorEngine.canvas(width: image.width, height: image.height)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(RGB(255).color); ctx.fill(bounds)
        ctx.draw(image, in: bounds)
        dnpPhotoColor(ctx.data!.assumingMemoryBound(to: UInt8.self), UInt32(image.width*image.height),
                      Int32(vibrance), Int32(contrast), Int32(yellow), Int32(shadows))
        guard let result = ctx.makeImage() else { throw PrintError("Couldn’t prepare the photo.") }
        return result
    }
}
