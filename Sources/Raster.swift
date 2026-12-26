import AppKit

// Submit already-rendered DS620 RGB to the same vendor raster filter used
// for PDFs. The raw chart skips the ICC transform. A profiled job does it once.
enum Raster {
    static func write(_ photos: [Photo], settings: Settings, plan: ColorPlan, chart: ChartMode?,
                      driver: Driver, ppd: String, url: URL) throws {
        let config = chart == nil ? settings : ColorChart.settings(for: settings)
        let job = try driver.job(config)
        let pages = chart == nil ? photos.count * config.copies : 1
        guard pages > 0, pages <= Int(UInt32.max) else { throw PrintError("Invalid page count.") }
        let engine = try ColorEngine(plan, mode: chart ?? .adjusted)
        let params = "PageSize=\(config.sheet.media) Cutter=Normal Finish=\(config.finish.code) Resolution=\(config.quality.code) ColorModel=RGB AdjustmentsEnabled=False BonusPrint=False"
        var header = cups_page_header2_t()
        let width = Int((job.page.width*300/72).rounded())
        let height = Int((job.page.height*(config.quality == .high ? 600 : 300)/72).rounded())
        guard dnpHeader(ppd, params, &header), Int(header.cupsWidth) == width, Int(header.cupsHeight) == height else {
            throw PrintError("The DNP driver’s raster settings don’t match this job. Check the driver and paper size.")
        }
        header.cupsInteger.0 = UInt32(pages)
        header.NumCopies = 1
        let file = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard file >= 0 else { throw PrintError("Can’t create the print spool file.") }
        defer { close(file) }
        guard let raster = cupsRasterOpen(file, CUPS_RASTER_WRITE) else { throw PrintError("Couldn’t start the raster job.") }
        defer { cupsRasterClose(raster) }
        for index in 0..<(chart == nil ? photos.count : 1) {
            try autoreleasepool {
                let ctx = try ColorEngine.canvas(width: width, height: height)
                ctx.scaleBy(x: CGFloat(width)/job.page.width, y: CGFloat(height)/job.page.height)
                if let chart {
                    ColorChart.draw(ctx, settings: config, plan: plan, mode: chart, page: job.page)
                } else {
                    let photo = photos[index]
                    let source = try photo.original()
                    Layout(photo, config).draw(ctx, photo: photo, source: source, page: job.page, units: 72)
                }
                var rgb = try engine.pixels(ctx)
                let bytes = UInt32(rgb.count)
                for _ in 0..<config.copies {
                    guard cupsRasterWriteHeader2(raster, &header) == 1,
                          cupsRasterWritePixels(raster, &rgb, bytes) == bytes else {
                        throw PrintError("The print file is incomplete. Check free storage.")
                    }
                }
            }
        }
    }
}
