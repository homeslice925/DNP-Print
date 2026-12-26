import SwiftUI
import UniformTypeIdentifiers

// C combines a fixed printer transform with a per-image rendering. Only
// the former belongs in an exported ICC or a calibration chart.
enum PrintProfile: Equatable, Codable {
    case c, icc(ColorPlan), printer

    var color: ColorPlan? {
        switch self {
        case .c: return ColorPlan(tone: .lift)
        case .icc(let plan): return plan
        case .printer: return nil
        }
    }

    func prepare(_ photo: Photo) throws -> Photo {
        if self == .c { return try Comparison.applyingC(to: photo) }
        if photo.usesProfileC { return try photo.version(camera: false) }
        return photo
    }

    static func load(_ defaults: UserDefaults) -> PrintProfile {
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: "printProfile"),
           let saved = try? decoder.decode(Self.self, from: data) { return saved }
        // Keep pre-existing custom ICCs when migrating from 1.2.
        if let data = defaults.data(forKey: "colorPlan"),
           let legacy = try? decoder.decode(ColorPlan.self, from: data),
           legacy != Self.c.color { return .icc(legacy) }
        return .c
    }
}

@MainActor final class Studio: ObservableObject {
    @Published var photos = [Photo]()
    @Published var selected: UUID?
    @Published var settings = Settings()
    @Published private(set) var profile: PrintProfile
    private let defaults: UserDefaults
    @Published var queues = [Printer]()
    @Published var queueID = ""
    @Published var checkingSupply = false
    @Published var setup = false
    @Published var colorLab = false
    @Published var comparing = false
    var openComparison = false
    @Published var undoAuto = [UUID:Photo]()
    @Published var busy: String?
    @Published var notice: String?
    @Published var errorText: String?
    @Published var confirmPrint = false
    @Published var confirmClear = false
    private var scanning = false
    private var pending = [URL]()

    var printer: Printer? { queues.first { $0.id == queueID } }
    var current: Photo? { photos.first { $0.id == selected } }
    var total: Int { photos.count * settings.copies }
    var printLabel: String { total == 0 ? "Print" : "Print \(total) \(total == 1 ? "photo" : "photos")" }
    var needsSetup: Bool { printer == nil || printer?.problem != nil }
    var canPrint: Bool { !needsSetup && !photos.isEmpty && busy == nil && settings.compatible }
    var confirmation: String {
        var lines = ["\(photos.count) \(photos.count == 1 ? "photo" : "photos") × \(settings.copies) \(settings.copies == 1 ? "copy" : "copies") each",
                     "\(settings.size.rawValue) in  ·  \(settings.finish.rawValue)  ·  \(settings.quality.rawValue) quality"]
        if let color = settings.color {
            let label = profile == .c ? "Profile C · " : "ICC · "
            lines.append(label + color.summary)
            if profile == .c {
                let count = photos.filter { !$0.usesProfileC }.count
                if count > 0 { lines.append("Individual color overrides · \(count)") }
            }
        }
        lines.append("Check that the printer has \(settings.roll.rawValue) paper and matching ribbon.")
        if settings.needsTrim { lines.append(settings.trimPlacement.rawValue + " · " + settings.guidance) }
        if let name = printer?.name { lines.append(name) }
        return lines.joined(separator: "\n\n")
    }
    func autoDark() {
        guard busy == nil else { return }
        let original = photos
        busy = "Checking exposure in each photo…"
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try Comparison.adjustBatch(original)
                }.value
                let changed = zip(original,result).filter { a,b in a.cameraJPEG != b.cameraJPEG || a.adjustment != b.adjustment }
                for (photo,_) in changed { undoAuto[photo.id] = photo }
                photos = result
                notice = changed.isEmpty ? "No unedited dark photos found" : "Adjusted \(changed.count) of \(photos.count) photos. Review before printing."
            } catch { errorText = error.localizedDescription }
            finish()
        }
    }
    func undoDark() {
        for i in photos.indices {
            if var original = undoAuto[photos[i].id] {
                let current = photos[i]
                original.turns = current.turns; original.pan = current.pan; original.framing = current.framing
                original.orientation = current.orientation; original.zoom = current.zoom
                photos[i] = original
            }
        }
        undoAuto = [:]; notice = "Restored original color"
    }
    func setProfile(_ next: PrintProfile) {
        guard busy == nil else { return }
        colorLab = false
        let batch = photos
        if batch.isEmpty || (next != .c && profile != .c) {
            apply(next)
            return
        }
        busy = "Updating photo color…"
        Task {
            do {
                let updated = try await Task.detached(priority: .userInitiated) {
                    try batch.map { photo in try autoreleasepool { try next.prepare(photo) } }
                }.value
                // Commit only after the whole batch is ready.
                photos = updated
                undoAuto = [:]
                apply(next)
            } catch { errorText = error.localizedDescription }
            finish()
        }
    }

    private func apply(_ next: PrintProfile) {
        profile = next
        settings.color = next.color
        if next == .c {
            settings.quality = .high
            settings.finish = .glossy
        }
        defaults.set(try? JSONEncoder().encode(next), forKey: "printProfile")
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profile = PrintProfile.load(defaults)
        apply(profile)
        if let text = defaults.string(forKey: "mediaRoll"), let roll = PrintSize(rawValue: text) {
            settings.roll = roll
            if roll == .medium { settings.size = .medium }
        }
        if let text = defaults.string(forKey: "trimPlacement"), let placement = TrimPlacement(rawValue: text) {
            settings.trimPlacement = placement
        }
    }

    func setTrimPlacement(_ placement: TrimPlacement) {
        settings.trimPlacement = placement
        defaults.set(placement.rawValue, forKey: "trimPlacement")
    }

    func refreshSupply() {
        guard !checkingSupply, let device = printer else { return }
        checkingSupply = true
        Task {
            defer { checkingSupply = false }
            do {
                try await Task.detached { try device.requestSupply() }.value
                for _ in 0..<12 {
                    try await Task.sleep(for: .seconds(1))
                    scan()
                    if printer?.id != device.id || (printer?.supply != device.supply && printer?.canQuery == true) { return }
                }
                notice = "Showing the last reported count. The driver may still be updating."
            } catch { errorText = error.localizedDescription }
        }
    }

    func scan() {
        guard !scanning, !confirmPrint else { return }
        scanning = true
        Task {
            let list = await Task.detached(priority: .userInitiated) { Printer.scan() }.value
            scanning = false
            guard !confirmPrint else { return }
            if list != queues { queues = list }
            if printer == nil {
                queueID = list.first(where: { $0.problem == nil })?.id ?? list.first?.id ?? ""
            }
        }
    }

    func choose() {
        guard busy == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add Photos"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if busy != nil || confirmPrint { pending.append(contentsOf: urls); return }
        notice = nil
        let selectedProfile = profile
        busy = selectedProfile == .c ? "Applying profile C…" : "Reading photos…"
        Task {
            let (files, bad) = await Task.detached(priority: .userInitiated) {
                var files = [Photo](), bad = [String]()
                for url in urls {
                    autoreleasepool {
                        do { files.append(try selectedProfile.prepare(Photo(url: url))) }
                        catch { bad.append(url.lastPathComponent) }
                    }
                }
                return (files, bad)
            }.value
            photos += files
            if let first = files.first {
                selected = first.id
                if openComparison { comparing = true }
            }
            openComparison = false
            if !bad.isEmpty { errorText = "Couldn’t open \(bad.count) file(s).\n" + bad.prefix(5).joined(separator: "\n") }
            finish()
        }
    }

    func update(_ id: UUID, _ action: (inout Photo) -> Void) {
        if let index = photos.firstIndex(where: { $0.id == id }) { action(&photos[index]) }
    }
    func remove(_ id: UUID) {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return }
        undoAuto[id] = nil
        photos.remove(at: i)
        if id == selected { selected = photos.isEmpty ? nil : photos[min(i, photos.count - 1)].id }
        notice = nil
    }
    func clear() {
        undoAuto = [:]; photos = []; selected = nil; notice = nil; settings.copies = 1
    }
    func advance(_ delta: Int) {
        guard let index = photos.firstIndex(where: { $0.id == selected }) else { return }
        selected = photos[(photos.count + index + delta) % photos.count].id
    }

    func save() {
        guard busy == nil, !photos.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "DNP Print \(settings.size.fileLabel).pdf"
        panel.message = "One page per photo at actual size, without extra copies."
        if settings.color != nil { panel.message = "Save a soft proof in sRGB for screen viewing. Print directly from DNP Print to use the ICC profile." }
        if panel.runModal() == .OK, let url = panel.url { output(pdf: url) }
    }
    func output(pdf: URL? = nil) {
        guard busy == nil, !photos.isEmpty, pdf != nil || canPrint else { return }
        let batch = photos, config = settings, device = printer
        notice = nil
        busy = pdf != nil ? "Saving PDF…" : "Preparing print job…"
        Task {
            do {
                notice = try await Task.detached(priority: .userInitiated) { () throws -> String in
                    if let pdf {
                        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
                        defer { try? FileManager.default.removeItem(at: temp) }
                        try Document.write(batch, settings: config, to: temp)
                        try Document.verify(temp, count: batch.count)
                        try Data(contentsOf: temp, options: .mappedIfSafe).write(to: pdf, options: .atomic)
                        return "Saved \(pdf.lastPathComponent)"
                    }
                    guard let device else { throw PrintError("Select a DS620 printer.") }
                    let number = try device.send(batch, settings: config)
                    return "Job #\(number) sent to \(device.name)"
                }.value
            } catch { errorText = error.localizedDescription }
            finish()
        }
    }

    private func finish() {
        busy = nil
        processPending()
    }
    func processPending() {
        guard !pending.isEmpty, busy == nil, !confirmPrint else { return }
        let urls = pending; pending = []
        add(urls)
    }
}

enum SetupLinks {
    static var package: URL? {
        guard let folder = UserDefaults.standard.string(forKey: "setupFolder") else { return nil }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
            .appendingPathComponent("DNP Photo Printer Driver 5.2.7.pkg")
        return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
    }
    static let downloads = URL(string: "https://www.dnpphoto.com/downloads?search=1&search_category=6&search_product=2&search_product_type=6")!
    static let preferences = URL(string: "x-apple.systempreferences:com.apple.Print-Scan-Settings.extension")!
    static let center = URL(fileURLWithPath: "/System/Applications/Utilities/Print Center.app")
}
