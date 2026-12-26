import AppKit

extension Checks {
    static func checkCorner(_ file: URL, _ driver: Driver, _ photos: [Photo]) throws {
        let pdf = CGPDFDocument(file as CFURL)!
        for (i, photo) in photos.enumerated() {
            let page = pdf.page(at: i + 1)!
            let size = photo.orient(PrintSize.large.inches).scaled(144)
            let frame = photo.orient(PrintSize.medium.inches).scaled(144)
            let ctx = try ColorEngine.canvas(width: Int(size.width), height: Int(size.height))
            ctx.scaleBy(x: 2, y: 2)
            ctx.drawPDFPage(page)
            let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
            func white(_ x: Int, _ y: Int) -> Bool {
                let p = pixels.advanced(by: (y * ctx.width + x) * 4)
                return min(p[0], p[1], p[2]) > 245
            }
            let w = Int(frame.width), h = Int(frame.height)
            // Image starts in the top left. The two rules start immediately
            // outside the image and intersect in the one-inch discard area.
            precondition(!white(0, 0) && !white(0, h-1) && !white(w-1, 0))
            precondition(!white(w, h/2) && !white(w/2, h))
            precondition(!white(w, h+12) && !white(w+12, h))
            precondition((w+3..<ctx.width).allSatisfy { white($0, h/2) })
            precondition((h+3..<ctx.height).allSatisfy { white(w/2, $0) })
            precondition(white(w+12, h+12))
        }
        let plan = ColorPlan(tone: .lift)
        guard FileManager.default.fileExists(atPath: plan.url.path) else { return }
        let white = try ColorEngine(plan).device(RGB(255))
        let url = path("corner.ras")
        defer { try? FileManager.default.removeItem(at: url) }
        for quality in Quality.allCases {
            let config = Settings(color: plan, size: .medium, roll: .large, quality: quality)
            try? FileManager.default.removeItem(at: url)
            try Raster.write(photos, settings: config, plan: plan, chart: nil, driver: driver,
                             ppd: path("DS620.ppd").path, url: url)
            let fd = open(url.path, O_RDONLY)
            let raster = cupsRasterOpen(fd, CUPS_RASTER_READ)!
            defer { cupsRasterClose(raster); close(fd) }
            for photo in photos {
                var header = cups_page_header2_t()
                precondition(cupsRasterReadHeader2(raster, &header) == 1)
                let width = Int(header.cupsWidth), height = Int(header.cupsHeight)
                let yDPI = quality == .high ? 600 : 300
                var data = [UInt8](repeating: 0, count: width * height * 3)
                let count = UInt32(data.count)
                precondition(cupsRasterReadPixels(raster, &data, count) == count)
                // Landscape rotates counterclockwise onto the portrait driver
                // page. Count from the two retained physical edges in both cases.
                func blank(_ x: Int, _ y: Int) -> Bool {
                    let row = photo.landscape ? height - 1 - y : y
                    let i = 3 * (row * width + x)
                    return RGB(Int(data[i]), Int(data[i+1]), Int(data[i+2])) == white
                }
                let cutX = (width - 6*300)/2 + 5*300
                let cutY = (height - 8*yDPI)/2 + 7*yDPI
                precondition(!blank(0, 0) && !blank(0, cutY/2) && !blank(cutX/2, 0))
                precondition(!blank(cutX-1, cutY-1))
                precondition(!blank(cutX+1, cutY+12) && !blank(cutX+12, cutY+1))
                precondition(blank(cutX+10, cutY/2) && blank(cutX/2, cutY+10))
                precondition(blank(width-1, height-1))
            }
        }
        print("Verified two-cut 5 × 7 PDF and profiled raster edges, overscan and trim guides in both orientations at both resolutions")
    }
}
