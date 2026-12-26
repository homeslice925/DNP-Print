import AppKit

extension Checks {
    static func rasterChecks(_ profile: ColorPlan, _ driver: Driver, _ photo: Photo) throws {
        var settings = Settings()
        settings.color = profile
        settings.copies = 3
        settings.finish = .matte
        let file = path("test.ras")
        func test(_ chart: ChartMode?, size: PrintSize) throws {
            settings.roll = size; settings.size = size
            try? FileManager.default.removeItem(at: file)
            try Raster.write(chart == nil ? [photo] : [], settings: settings, plan: profile, chart: chart,
                             driver: driver, ppd: path("DS620.ppd").path, url: file)
            let fd = open(file.path, O_RDONLY)
            let r = cupsRasterOpen(fd, CUPS_RASTER_READ)!
            defer { cupsRasterClose(r); close(fd) }
            var h = cups_page_header2_t()
            let engine = try ColorEngine(profile, mode: chart ?? .adjusted)
            let count = chart == nil ? 3 : 1
            for _ in 0..<count {
                precondition(cupsRasterReadHeader2(r, &h) == 1)
                precondition(h.cupsInteger.0 == count && h.cupsInteger.2 == 1 && h.NumCopies == 1)
                let w = Int(h.cupsWidth), height = Int(h.cupsHeight)
                var bytes = [UInt8](repeating: 0, count: w*height*3)
                let n = UInt32(bytes.count)
                precondition(cupsRasterReadPixels(r, &bytes, n) == n)
                func pixel(_ x: Int, _ y: Int) -> RGB {
                    let i = (y*w+x)*3
                    return RGB(Int(bytes[i]),Int(bytes[i+1]),Int(bytes[i+2]))
                }
                if let chart {
                    for (row, patches) in ColorChart.rows.enumerated() {
                        for (col, patch) in patches.enumerated() {
                            let factor = settings.size.inches.height / 6 * 300/72
                            let x = (33.5 + CGFloat(col)*40.5 - 216)*factor
                            let y = (225.5 - CGFloat(row)*43.5 - 144)*factor
                            let a = Int(CGFloat(w)/2 + (size == .small ? x : -y))
                            let b = Int(CGFloat(height)/2 - (size == .small ? y : x)*(settings.quality == .standard ? 1 : 2))
                            let actual = pixel(a,b)
                            let expected = engine.device(patch.rgb)
                            precondition(actual == expected, "\(patch.id) \(chart) \(actual) vs \(expected)")
                        }
                    }
                } else {
                    let diagnostic = "red \(pixel(w/6,height/2)) vs \(engine.device(RGB(255,0,0))) blue \(pixel(5*w/6,height/2)) vs \(engine.device(RGB(0,0,255)))"
                    precondition(pixel(w/6,height/2) == engine.device(RGB(255,0,0)), diagnostic)
                    precondition(pixel(5*w/6,height/2) == engine.device(RGB(0,0,255)))
                }
            }
            precondition(cupsRasterReadHeader2(r,&h) == 0)
        }
        for mode in ChartMode.allCases { try test(mode, size: .small) }
        try test(.raw, size: .medium)
        settings.quality = .high
        try test(.adjusted, size: .large)
        settings.quality = .standard
        try test(nil, size: .small)
        print("Verified 250 patch centers, one-page charts, profiled photos, finish and copy count")
    }

    static func colorChecks(_ driver: Driver, _ photo: Photo) throws {
        let fixture = "*MediaRemaining: 143\n*PrinterMediaCountMax: 400\n*PrinterInstalledMedia: 00301\n"
        let p = Date(timeIntervalSince1970: 100)
        let current = Supply.read(ppd: fixture, modified: p, message: "189/400", name:"DS620A 6x4", changed:"90")
        precondition(current?.remaining == 143 && current?.media == .small)
        let newer = Supply.read(ppd: fixture, modified: p, message: "142/400", name:"DS620A 6x4", changed:"110")
        precondition(newer?.remaining == 142 && newer?.media == .small)
        let large = Supply.read(ppd: "", modified: p, message: "0/200", name:"DS620A 6x8", changed:"120")
        precondition(large?.remaining == 0 && large?.media == .large)
        let profile = ColorPlan(tone: .lift)
        let chart = path("Device RGB.pdf")
        try ColorChart.referencePDF(chart, settings: Settings())
        inspect(chart, [CGSize(width: 432, height: 288)])
        guard FileManager.default.fileExists(atPath: ColorPlan.standard.path) else {
            print("DS620 driver absent, skipping installed-profile tests")
            return
        }
        for url in ColorPlan.profiles {
            let plan = ColorPlan(url: url, tone: .lift)
            let data = try plan.data()
            let updated = try plan.adjustedICC(data)
            let copy = path("Updated.icc")
            try updated.write(to: copy)
            precondition(data != updated && CGColorSpace(iccData: updated as CFData)?.model == .rgb)
            let reopened = try ColorEngine(ColorPlan(url: copy))
            let normal = try ColorEngine(plan, mode: .base)
            let edited = try ColorEngine(plan)
            precondition(edited.device(RGB(128)).r > normal.device(RGB(128)).r)
            for patch in ColorChart.rows.joined() { precondition(reopened.device(patch.rgb) == edited.device(patch.rgb)) }
            let match = Observation(id: "B1", expected: RGB(128), matched: RGB(128))
            precondition(normal.estimate([match]) == Tone())
            let dark = Observation(id: "B1", expected: RGB(128), matched: RGB(100))
            precondition(normal.estimate([dark]).midtones > 0)
            let light = Observation(id: "B1", expected: RGB(128), matched: RGB(160))
            precondition(normal.estimate([light]).midtones < 0)
            print("Verified ICC copy and tone correction", plan.name)
        }
        try rasterChecks(profile, driver, photo)
        var settings = Settings()
        settings.color = profile
        try Document.write([photo], settings: settings, to: path("proof-icc.pdf"))
        inspect(path("proof-icc.pdf"), [CGSize(width:432, height:288)])
    }
}
