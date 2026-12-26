import SwiftUI
import UniformTypeIdentifiers

struct Level: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var tint = Color.mintInk
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).frame(width: 60, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .controlSize(.small).tint(tint).accessibilityLabel(title)
            Text(String(value)).font(.system(size: 12).monospacedDigit())
                .frame(width: 31, alignment: .trailing)
        }.frame(height: 21)
    }
}

struct ColorLab: View {
    @ObservedObject var studio: Studio
    @State private var plan: ColorPlan
    @State private var choseC: Bool
    @State private var mode = ChartMode.raw
    @State private var selected = ColorChart.middle
    @State private var match = RGB(128)
    @State private var observations = [ChartMode: [String:Observation]]()
    @State private var showProof = false
    @State private var showPhoto = false
    @State private var proofPhoto: CGImage?
    @State private var previewPatches = [String:RGB]()
    @State private var predicted = [String:RGB]()
    @State private var confirm = false
    @State private var sending = false
    @State private var note = ""
    @State private var problem: String?
    @State private var working = true
    @State private var instructions = false
    private let choices = ColorPlan.profiles

    init(studio: Studio) {
        self.studio = studio
        _plan = State(initialValue: studio.settings.color ?? ColorPlan())
        _choseC = State(initialValue: studio.profile == .c)
        _mode = State(initialValue: studio.profile == .c ? .adjusted : .raw)
        _showProof = State(initialValue: studio.profile == .c)
    }

    private var profile: PrintProfile { choseC && plan == PrintProfile.c.color ? .c : .icc(plan) }
    private var profileDetail: String {
        if profile == .c { return "DS620_cAM · Auto shadows per photo" }
        return plan.url.path == ColorPlan.standard.path ? "DNP standard media · US" : plan.url.lastPathComponent
    }
    private var config: Settings { ColorChart.settings(for: studio.settings) }
    private var entries: [String: Observation] { observations[mode] ?? [:] }
    private var title: String { "\(config.size.rawValue) in  ·  \(config.finish.rawValue)  ·  \(config.quality.rawValue)" }
    private var target: RGB { mode == .raw ? predicted[selected.id] ?? selected.rgb : selected.rgb }
    private var description: String {
        switch mode {
        case .raw: return "Sends RGB values directly to the DNP driver. No ICC conversion. Compare the print to the profile’s prediction."
        case .base: return "Uses the original ICC without adjustments. Compare the print to the screen targets to estimate a correction."
        case .adjusted: return "Uses your edited ICC. Compare this print to the original screen targets to check the correction."
        }
    }

    private struct Key: Equatable {
        var plan: ColorPlan
        var profile: PrintProfile
        var mode: ChartMode
        var photo: UUID?
        var showPhoto: Bool
    }
    private func refresh(_ key: Key) async {
        working = true
        do {
            try await Task.sleep(for: .milliseconds(90))
            let photo = showPhoto ? studio.current : nil
            let (table, raw, proof) = try await Task.detached(priority: .userInitiated) {
                let processor = try ColorEngine(key.plan, mode: key.showPhoto ? .adjusted : key.mode)
                let input = try ColorEngine(key.plan, mode: .raw)
                var table = [String:RGB](), raw = [String:RGB]()
                for patch in ColorChart.rows.joined() {
                    table[patch.id] = processor.appearance(patch.rgb)
                    raw[patch.id] = input.appearance(patch.rgb)
                }
                let proof = try photo.map { try processor.proof(key.profile.prepare($0).preview) }
                return (table, raw, proof)
            }.value
            guard !Task.isCancelled else { return }
            let firstLoad = predicted.isEmpty
            previewPatches = table; predicted = raw; proofPhoto = proof
            if firstLoad { start(selected) }
            working = false
        } catch {
            guard !Task.isCancelled else { return }
            working = false; previewPatches = [:]; predicted = [:]; proofPhoto = nil
            problem = error.localizedDescription
        }
    }

    private func start(_ patch: Patch) {
        selected = patch
        match = entries[patch.id]?.matched ?? (mode == .raw ? predicted[patch.id] ?? patch.rgb : patch.rgb)
    }
    private func choose(_ choice: PrintProfile) {
        guard let new = choice.color else { return }
        do {
            let data = try new.data()
            _ = try new.adjustedICC(data)
            _ = try ColorEngine(new)
            if choice != profile { predicted = [:]; observations = [:] }
            choseC = choice == .c
            plan = new; note = ""
            if choseC { mode = .adjusted; showProof = true }
        } catch { problem = error.localizedDescription }
    }
    private func openProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["icc", "icm"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Choose ICC"
        if panel.runModal() == .OK, let url = panel.url { choose(.icc(ColorPlan(url: url))) }
    }
    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(plan.name) - DNP Print.icc"
        panel.allowedContentTypes = [UTType(filenameExtension: "icc")!]
        panel.message = "Save a separate RGB printer profile with these corrections."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let target = url.resolvingSymlinksInPath().path
            guard target != plan.url.resolvingSymlinksInPath().path,
                  !target.hasPrefix(ColorPlan.folder.path + "/") else {
                throw PrintError("Choose a new file. Keep the starting profile intact.")
            }
            let data = try plan.adjustedICC(plan.data())
            guard CGColorSpace(iccData: data as CFData)?.model == .rgb else { throw PrintError("The adjusted profile failed validation.") }
            try data.write(to: url, options: .atomic)
            note = "Saved \(url.lastPathComponent)"
        } catch { problem = error.localizedDescription }
    }
    private func estimate() {
        do {
            let engine = try ColorEngine(plan, mode: .base)
            plan.tone = engine.estimate(Array(entries.values))
            note = "Estimated from \(entries.count) matches. Check Adjusted ICC."
            mode = .adjusted
        } catch { problem = error.localizedDescription }
    }

    private func printChart() {
        guard let device = studio.printer, !sending else { return }
        var settings = config; settings.color = plan
        let chart = mode
        sending = true; note = ""
        Task {
            do {
                let id = try await Task.detached(priority: .userInitiated) { [settings] in
                    try device.send([], settings: settings, chart: chart)
                }.value
                note = "Queued \(chart.rawValue) chart as job #\(id)."
            } catch { problem = error.localizedDescription }
            sending = false
        }
    }

    private var chartGrid: some View {
        VStack(spacing: 4) {
            ForEach(ColorChart.rows.indices, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(ColorChart.rows[row]) { item in
                        let active = item.id == selected.id
                        let color = showProof ? previewPatches[item.id] ?? item.rgb : item.rgb
                        Button { start(item) } label: {
                            VStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 3).fill(Color(cgColor: color.color))
                                    .frame(height: 30)
                                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.14)))
                                    .overlay(RoundedRectangle(cornerRadius: 4).inset(by: -2).stroke(active ? Color.mintInk : .clear, lineWidth: 2))
                                HStack(spacing: 2) {
                                    if entries[item.id] != nil { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)) }
                                    Text(item.id)
                                    if row < 2 { Text(String(item.rgb.r)).foregroundStyle(Color.quiet) }
                                }.font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(active || entries[item.id] != nil ? Color.mintInk : .white)
                            }.padding(.vertical, 2).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("\(item.id) · RGB \(item.rgb.text)")
                    }
                }
            }
        }
    }

    private func swatch(_ label: String, _ value: RGB) -> some View {
        VStack(spacing: 6) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.quiet)
            RoundedRectangle(cornerRadius: 6).fill(Color(cgColor: value.color))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.16))).frame(height: 62)
            Text(value.text).font(.system(size: 11).monospacedDigit())
        }.frame(width: 104)
    }

    private var matching: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Match \(selected.id)").font(.headline)
                Text("Move the sliders until the right swatch looks like the print.")
                    .font(.system(size: 12)).foregroundStyle(Color.quiet)
                Spacer()
            }
            HStack(spacing: 13) {
                swatch(mode == .raw ? "ICC prediction" : "Screen target", target)
                swatch("Paper match", match)
                VStack(spacing: 4) {
                    Level(title: "Lightness", value: Binding(get: { (match.r + match.g + match.b)/3 }, set: {
                        match = match.adding($0 - (match.r + match.g + match.b)/3)
                    }), range: 0...255)
                    Level(title: "Red", value: $match.r, range: 0...255, tint: .red)
                    Level(title: "Green", value: $match.g, range: 0...255, tint: .green)
                    Level(title: "Blue", value: $match.b, range: 0...255, tint: .blue)
                }.padding(.leading, 6)
            }
            HStack(spacing: 12) {
                Button(entries[selected.id] == nil ? "Record Match" : "Update Match") {
                    observations[mode, default: [:]][selected.id] = Observation(id: selected.id, expected: target, matched: match)
                }.buttonStyle(ActionStyle(height: 30))
                if !entries.isEmpty {
                    Button("Clear \(entries.count) \(entries.count == 1 ? "match" : "matches")") {
                        observations[mode] = [:]; match = target
                    }.buttonStyle(.plain).foregroundStyle(Color.quiet)
                }
                Spacer()
                if mode != .adjusted {
                    Button("Estimate Correction") { estimate() }
                        .buttonStyle(ActionStyle(primary: true, height: 30)).disabled(entries.isEmpty)
                } else {
                    Text("Check against the target").font(.caption).foregroundStyle(Color.quiet)
                }
            }
        }.disabled(working || predicted.isEmpty)
    }

    private var chartPane: some View {
        VStack(alignment: .leading, spacing: 9) {
            Options(choices: ChartMode.allCases, selection: $mode, height: 34)
            Text(description).font(.system(size: 12)).lineSpacing(2).foregroundStyle(Color.quiet)
                .frame(height: 33, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            HStack {
                Caption(showProof ? "Estimated print" : "Screen targets")
                Spacer()
                Toggle("Soft proof", isOn: $showProof).toggleStyle(.switch).controlSize(.mini)
            }.frame(height: 21)
            chartGrid
            Divider()
            matching
        }
    }

    private var photoPane: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let photo = studio.current {
                Caption("Selected photo   /   Adjusted ICC")
                Text(photo.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { index in
                        VStack(spacing: 12) {
                            Text(index == 0 ? "Current photo" : "Estimated print").font(.callout)
                            Image(decorative: index == 0 ? photo.preview : proofPhoto ?? photo.preview, scale: 1)
                                .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                Text("Soft proof of the full source photo. The main preview shows your crop and rotation.").foregroundStyle(Color.quiet)
            } else { Text("Add a photo in the main window to compare it here.") }
        }
    }

    private var adjustments: some View {
        VStack(alignment: .leading, spacing: 13) {
            Caption("Printer profile")
            HStack(spacing: 8) {
                Menu {
                    Button("C · Auto") { choose(.c) }
                    Divider()
                    ForEach(choices, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { choose(.icc(ColorPlan(url: url))) }
                    }
                    Divider()
                    Button("Open ICC or ICM…") { openProfile() }
                } label: { Text(profile == .c ? "C · Auto" : plan.name).lineLimit(1).truncationMode(.middle) }
                ToolButton(icon: "folder", help: "Choose a printer ICC or ICM file", action: openProfile)
            }
            Text(profileDetail)
                .font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.quiet)
            Divider()
            HStack {
                Caption("ICC adjustments")
                Spacer()
                Button("Reset") { plan.tone = Tone() }.buttonStyle(.plain).foregroundStyle(Color.mintInk)
            }
            Level(title: "Midtones", value: $plan.tone.midtones, range: -45...45)
            Level(title: "Shadows", value: $plan.tone.shadows, range: -55...55)
            Button { plan.tone = .lift; mode = .adjusted } label: {
                Label("Lift dark prints", systemImage: "sun.max.fill").frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle(height: 32))
            Divider()
            Level(title: "Red", value: $plan.tone.red, range: -25...25, tint: .red)
            Level(title: "Green", value: $plan.tone.green, range: -25...25, tint: .green)
            Level(title: "Blue", value: $plan.tone.blue, range: -25...25, tint: .blue)
            Text(profile == .c ? "C uses the camera JPEG when available, glossy finish and high quality. Editing these sliders switches to a custom ICC." : "Positive values add light. These controls affect Adjusted ICC and your photo prints when applied.")
                .font(.system(size: 12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { export() } label: {
                Label("Export ICC Copy…", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle(height: 34))
            Button { studio.setProfile(.printer) } label: {
                Text("Use Printer Default").frame(maxWidth: .infinity)
            }.buttonStyle(.plain).foregroundStyle(Color.quiet).padding(.vertical, 3)
        }.padding(20).frame(width: 305).background(Color.panel)
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Match a print by eye").font(.title3.bold())
            Text("1. Use even light. Turn off True Tone and Night Shift. Set display brightness so screen white looks close to the paper.")
            Text("2. Choose Base ICC for a normal comparison or Device RGB to see unprofiled output. Print one chart. Keep the same paper, finish and lighting.")
            Text("3. Select A7, B1 and B5 in turn. Match each right swatch to the paper, then record it. Start with grays. Bright colors can be outside the printer’s range.")
            Text("4. Estimate the correction and check Adjusted ICC. Apply it for photos or export a new printer profile. Don’t apply a second correction to an exported copy.")
            Text("Matches are temporary. Applied settings persist. A visual match is an estimate. Precise profiling requires a measurement instrument.")
                .foregroundStyle(Color.quiet)
        }.lineSpacing(2).padding(20).frame(width: 390).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        let key = Key(plan: plan, profile: profile, mode: mode, photo: studio.selected, showPhoto: showPhoto)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "paintpalette.fill").font(.title2).foregroundStyle(Color.mintInk)
                Text("Print Color").font(.system(size: 18, weight: .bold))
                ToolButton(icon: "questionmark.circle", help: "How to match your print") { instructions = true }
                    .popover(isPresented: $instructions) { help }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                if studio.current != nil {
                    Button(showPhoto ? "Show Chart" : "Compare Photo") { showPhoto.toggle() }.buttonStyle(ActionStyle(height: 31))
                }
                Button("Cancel") { studio.colorLab = false }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 22).frame(height: 55).background(Color.panel)
            Divider()
            HStack(spacing: 0) {
                Group {
                    if showPhoto { photoPane } else { chartPane }
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                adjustments
            }
            Divider()
            HStack(spacing: 12) {
                Button { confirm = true } label: {
                    Label(sending ? "Preparing…" : "Print 1 Chart…", systemImage: "printer")
                }.buttonStyle(ActionStyle(height: 36)).disabled(studio.needsSetup || working || predicted.isEmpty || showPhoto)
                VStack(alignment: .leading, spacing: 3) {
                    Text(studio.needsSetup ? "Check the DS620A queue" : "\(mode.rawValue)  ·  \(title)")
                        .lineLimit(1).font(.system(size: 12, weight: .medium))
                    Text(note.isEmpty ? "One sheet only. Your photo batch stays separate." : note)
                        .font(.caption).lineLimit(1).foregroundStyle(note.isEmpty ? Color.quiet : Color.mintInk)
                }
                Spacer()
                Button("Apply to Photos") { studio.setProfile(profile) }
                    .buttonStyle(ActionStyle(primary: true, height: 36)).disabled(working || predicted.isEmpty)
            }.padding(.horizontal, 20).frame(height: 63).background(Color.panel)
        }
        .frame(width: 944, height: 686).background(Color.deep).tint(Color.mintInk)
        .disabled(sending).interactiveDismissDisabled(sending)
        .task(id: key) { await refresh(key) }
        .onChange(of: mode) { _, new in
            showProof = new == .adjusted
            start(selected)
        }
        .onChange(of: plan.tone) { _, _ in observations[.adjusted] = [:] }
        .alert("Print one \(mode.rawValue) chart?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Print Chart") { printChart() }
        } message: {
            Text("\(studio.printer?.name ?? "DS620A")\n\(title)\nLoaded roll  \(config.roll.rawValue)\n\n\(description)\n\nNo photos will be printed.")
        }
        .alert("Print Color", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }
}
