import Foundation

extension Checks {
    @MainActor static func profileChecks(_ driver: Driver) async throws {
        let name = "DNPPrintTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let studio = Studio(defaults: defaults)
        precondition(studio.settings.trimPlacement == .corner)
        studio.setTrimPlacement(.centered)
        precondition(Studio(defaults: defaults).settings.trimPlacement == .centered)
        studio.setTrimPlacement(.corner)
        precondition(Studio(defaults: defaults).settings.trimPlacement == .corner)
        func ready() async throws {
            while studio.busy != nil { try await Task.sleep(for: .milliseconds(20)) }
            precondition(studio.errorText == nil, studio.errorText ?? "")
        }
        precondition(studio.profile == .c && studio.settings.color == ColorPlan(tone: .lift))
        precondition(studio.settings.finish == .glossy && studio.settings.quality == .high)
        studio.add([path("tone-50.png"), path("tone-164.png")])
        studio.add([path("tone-90.png")])
        try await ready()
        precondition(studio.photos.count == 3 && studio.photos.allSatisfy(\.usesProfileC))
        let edits = studio.photos.map(\.adjustment)
        precondition(edits[0].shadows > edits[2].shadows && edits[2].shadows > 0 && edits[1] == .natural)
        let id = studio.photos[0].id
        studio.update(id) { $0.zoom = 2; $0.turns = 1; $0.pan.x = 0.4 }
        studio.setProfile(.printer)
        try await ready()
        precondition(studio.photos.allSatisfy { !$0.usesProfileC && $0.adjustment == .init() })
        precondition(Studio(defaults: defaults).profile == .printer && studio.settings.color == nil)
        studio.setProfile(.icc(ColorPlan(tone: .lift)))
        precondition(Studio(defaults: defaults).profile == .icc(ColorPlan(tone: .lift)))
        studio.setProfile(.c)
        try await ready()
        studio.setProfile(.c)
        try await ready()
        let first = studio.photos[0]
        precondition(first.id == id && first.zoom == 2 && first.turns == 1 && first.pan.x == 0.4)
        precondition(studio.photos.map(\.adjustment) == edits)
        precondition(Studio(defaults: defaults).profile == .c)
        print("Verified C on queued imports, profile switching, saved selection, crop preservation and repeated application")

        guard let path = ProcessInfo.processInfo.environment["DNP_TEST_PHOTO"] else { return }
        let url = URL(fileURLWithPath: path)
        studio.clear()
        studio.add([url])
        try await ready()
        let photo = studio.photos[0]
        let comparison = try Comparison(Photo(url: url))
        let reference = try comparison.photos(comparison.recommended)[2]
        precondition(photo.cameraJPEG == reference.cameraJPEG && photo.adjustment == reference.adjustment)
        var settings = Settings()
        settings.quality = .high
        settings.color = ColorPlan(tone: .lift)
        func raster(_ image: Photo, _ config: Settings) throws -> Data {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ras")
            defer { try? FileManager.default.removeItem(at: output) }
            try Raster.write([image], settings: config, plan: config.color!, chart: nil, driver: driver,
                             ppd: Self.path("DS620.ppd").path, url: output)
            return try Data(contentsOf: output)
        }
        let actual = try raster(photo, studio.settings)
        let expected = try raster(reference, settings)
        precondition(actual == expected)
        print("C matches comparison C byte-for-byte:", actual.count, "bytes, camera JPEG:", photo.cameraJPEG, photo.pixels, photo.adjustment)
    }
}
