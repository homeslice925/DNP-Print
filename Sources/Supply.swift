import Foundation

struct Supply: Equatable {
    let remaining: Int
    let capacity: Int
    let media: PrintSize?
    let date: Date

    static func read(ppd: String, modified: Date, message: String, name: String, changed: String) -> Supply? {
        func value(_ field: String) -> Int? {
            let prefix = "*" + field + ":"
            guard let line = ppd.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(prefix) }) else { return nil }
            return Int(line.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: " \"\t")))
        }
        let sizes: [Int:PrintSize] = [300:.small,301:.small,210:.medium,211:.medium,310:.large,311:.large]
        let roll = value("PrinterInstalledMedia").flatMap { sizes[$0] }
        var result: Supply?
        if let count = value("MediaRemaining"), let total = value("PrinterMediaCountMax"),
           total > 0, (0...total).contains(count), roll != nil {
            result = Supply(remaining: count, capacity: total, media: roll, date: modified)
        }
        // The generic IPP fields can lag an entire batch behind the DNP PPD.
        let fields = message.split(separator: "/")
        let when = Date(timeIntervalSince1970: Double(changed) ?? 0)
        if fields.count == 2, let count = Int(fields[0]), let total = Int(fields[1]),
           total > 0, (0...total).contains(count), result == nil || when > modified {
            let label = name.lowercased().replacingOccurrences(of: " ", with: "")
            let media = PrintSize.allCases.first { label.contains($0.fileLabel) || label.contains(String($0.fileLabel.reversed())) }
            result = Supply(remaining: count, capacity: total, media: media ?? roll, date: when)
        }
        return result
    }
    func summary(_ settings: Settings) -> String {
        let unit = media.map { $0.fileLabel + " " } ?? ""
        return "\(remaining) / \(capacity) \(unit)prints left"
    }
}

extension Printer {
    func requestSupply() throws {
        guard problem == nil, driver != nil, canQuery,
              Self.scan().contains(where: { $0.id == id && $0.problem == nil && $0.canQuery }) else {
            throw PrintError("The printer is busy or unavailable. Try again when the queue is idle.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".command")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("#CUPS-COMMAND\nReportLevels\n".utf8).write(to: file, options: .atomic)
        var options: UnsafeMutablePointer<cups_option_t>?
        let n = cupsAddOption("document-format", "application/vnd.cups-command", 0, &options)
        defer { cupsFreeOptions(n, options) }
        guard n == 1, cupsPrintFile(id, file.path, "DNP Print - Check supply levels", n, options) > 0 else {
            throw PrintError("The DNP driver couldn’t check the roll.")
        }
    }
}
