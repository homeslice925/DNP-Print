import Foundation

enum Finish: String, CaseIterable {
    case glossy = "Glossy", matte = "Matte", fineMatte = "Fine Matte", luster = "Luster"
    var code: String { rawValue.replacingOccurrences(of: " ", with: "") }
}

enum Quality: String, CaseIterable {
    case standard = "Standard", high = "High"
    var code: String { self == .standard ? "300x300dpi" : "300x600dpi" }
}

extension PrintSize {
    var media: String {
        switch self {
        case .small: return "dnp6x4"
        case .medium: return "dnp5x7"
        case .large: return "dnp6x8"
        }
    }
}

// Read the dimensions from the installed DNP PPD. The DS620's 6x4 page
// is landscape and every page contains a few extra millimeters for bleed.
struct Driver: Equatable {
    var pages = [PrintSize: CGSize]()
    var choices = [String: Set<String>]()

    init?(_ ppd: String) {
        guard ppd.contains("*ModelName: \"Dai Nippon Printing DP-DS620"),
              ppd.contains("rastertodnp") else { return nil }
        for line in ppd.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", maxSplits: 2)
            guard fields.count >= 2, fields[0].first == "*",
                  let code = fields[1].split(whereSeparator: { $0 == "/" || $0 == ":" }).first else { continue }
            let key = String(fields[0].dropFirst())
            if key == "PaperDimension", let size = PrintSize.allCases.first(where: { $0.media == code }) {
                let parts = line.split(separator: "\"")
                guard parts.count > 1 else { continue }
                let numbers = parts[1].split(separator: " ").compactMap { Double($0) }
                guard numbers.count == 2 else { continue }
                let page = CGSize(width: numbers[0], height: numbers[1])
                let nominal = size.inches.scaled(72)
                let actual = page.landscape ? page.swapped : page
                guard abs(actual.width - nominal.width) < 18, abs(actual.height - nominal.height) < 18 else { continue }
                pages[size] = page
            } else if ["PageSize", "Cutter", "Finish", "Resolution", "BonusPrint"].contains(key) {
                choices[key, default: []].insert(String(code))
            }
        }
    }

    func job(_ settings: Settings) throws -> (page: CGSize, options: [String: String]) {
        guard settings.compatible else { throw PrintError(settings.guidance) }
        guard let page = pages[settings.sheet] else { throw PrintError("This DNP driver does not report the requested paper size.") }
        var options = ["PageSize": settings.sheet.media, "Cutter": "Normal",
                       "Finish": settings.finish.code, "Resolution": settings.quality.code]
        for (key, code) in options where choices[key]?.contains(code) != true {
            throw PrintError("This driver does not support \(key) \(code). Check the DNP driver and print options.")
        }
        if choices["BonusPrint"]?.contains("False") == true { options["BonusPrint"] = "False" }
        options["copies"] = String(settings.copies)
        options["number-up"] = "1"
        options["sides"] = "one-sided"
        options["print-scaling"] = "none"
        options["job-sheets"] = "none,none"
        return (page, options)
    }
}

struct Printer: Identifiable, Equatable {
    let id: String
    let name: String
    let driver: Driver?
    let problem: String?
    let supply: Supply?
    let canQuery: Bool

    static let filterPath = "/Library/Printers/DNP/DNP-DS.bundle/Contents/cups/filter/rastertodnp"
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: filterPath) }

    static func scan() -> [Printer] {
        var list: UnsafeMutablePointer<cups_dest_t>?
        let count = cupsGetDests(&list)
        defer { cupsFreeDests(count, list) }
        guard let list, count > 0 else { return [] }
        var result = [Printer]()
        for dest in UnsafeBufferPointer(start: list, count: Int(count)) where dest.instance == nil {
            let queue = String(cString: dest.name)
            guard !queue.contains("/"), !queue.hasPrefix(".") else { continue }
            func option(_ key: String) -> String {
                guard let ptr = cupsGetOption(key, dest.num_options, dest.options) else { return "" }
                return String(cString: ptr)
            }
            let label = option("printer-info")
            let model = option("printer-make-and-model")
            let identity = [queue, label, model, option("device-uri")].joined().lowercased().filter { $0.isLetter || $0.isNumber }
            let path = "/etc/cups/ppd/\(queue).ppd"
            let url = URL(fileURLWithPath: path)
            let ppd = (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let driver = Driver(ppd)
            guard driver != nil || identity.contains("ds620") || identity.contains("dnp620") else { continue }
            var problem: String?
            let reasons = option("printer-state-reasons").lowercased()
            if driver == nil || !installed {
                problem = "Select the Dai Nippon Printing DP-DS620 driver in Printers & Scanners."
            } else if option("printer-is-accepting-jobs") == "false" || option("printer-state") == "5" {
                problem = "The DNP queue is paused. Resume it in Printers & Scanners."
            } else if reasons.contains("offline") || reasons.contains("not-connected") {
                problem = "The printer is offline. Check the USB cable and power."
            } else if reasons.contains("-error") || reasons.contains("media-empty") {
                problem = "Check the paper, ribbon and printer status in Print Center."
            }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let supply = Supply.read(ppd: ppd, modified: modified, message: option("marker-message"),
                                     name: option("marker-names"), changed: option("marker-change-time"))
            let query = driver != nil && problem == nil && option("printer-state") == "3" &&
                ppd.contains("ReportLevels") && ppd.contains("application/vnd.cups-command")
            result.append(Printer(id: queue, name: label.isEmpty ? queue : label, driver: driver, problem: problem,
                                  supply: supply, canQuery: query))
        }
        return result.sorted { $0.id < $1.id }
    }

    func send(_ photos: [Photo], settings: Settings, chart: ChartMode? = nil) throws -> Int32 {
        guard let driver, problem == nil else { throw PrintError(problem ?? "DNP driver unavailable.") }
        let config = chart == nil ? settings : ColorChart.settings(for: settings)
        var job = try driver.job(config)
        let suffix = config.color != nil ? ".ras" : ".pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + suffix)
        defer { try? FileManager.default.removeItem(at: url) }
        if let plan = config.color {
            try Raster.write(photos, settings: config, plan: plan, chart: chart, driver: driver,
                             ppd: "/etc/cups/ppd/\(id).ppd", url: url)
            job.options["document-format"] = "application/vnd.cups-raster"
            job.options["copies"] = "1" // Raster pages already include all copies.
            job.options["AdjustmentsEnabled"] = "False"
            for key in ["Red","Green","Blue","Brightness","Contrast","Saturation","Gamma","Sharpness"] { job.options[key] = "0" }
        } else {
            guard chart == nil else { throw PrintError("Choose a base profile for the color chart.") }
            try Document.write(photos, settings: config, driverPage: job.page, to: url)
            try Document.verify(url, count: photos.count)
        }
        // Re-check identity and queue state after rendering. Never use the system default.
        guard Self.scan().contains(where: { $0.id == id && $0.driver == driver && $0.problem == nil }) else { throw PrintError("Printer changed or became unavailable. Check the queue and try again.") }
        var options: UnsafeMutablePointer<cups_option_t>?
        var count: Int32 = 0
        defer { cupsFreeOptions(count, options) }
        for (key, value) in job.options { count = cupsAddOption(key, value, count, &options) }
        guard count == job.options.count else { throw PrintError("Couldn’t configure print settings.") }
        let label = chart.map { "DNP chart • " + $0.rawValue } ?? ("DNP Print • " + config.size.fileLabel)
        let number = cupsPrintFile(id, url.path, label, count, options)
        guard number > 0 else { throw PrintError("Print queue error. " + String(cString: cupsLastErrorString())) }
        return number
    }
}
