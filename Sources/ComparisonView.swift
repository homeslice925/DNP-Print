import SwiftUI

struct ComparisonView: View {
    @ObservedObject var studio: Studio
    let photo: Photo
    @State private var comparison: Comparison?
    @State private var edits = PhotoAdjustment.rich
    @State private var image: CGImage?
    @State private var message = ""
    @State private var problem: String?
    @State private var confirm = false
    @State private var preparing = true
    @State private var sending = false
    @State private var selection = 2

    private var job: Settings { ColorChart.settings(for: studio.settings) }
    private var summary: String {
        "\(job.size.rawValue) in   ·   \(job.finish.rawValue)   ·   \(job.quality.rawValue)   ·   \(job.color?.name ?? "Printer default")"
    }
    private func load() async {
        do {
            let source = photo
            let choice = try await Task.detached(priority: .userInitiated) { try Comparison(source) }.value
            if photo.adjustment != PhotoAdjustment() { edits = photo.adjustment }
            else { edits = choice.recommended }
            comparison = choice
        } catch { problem = error.localizedDescription }
    }

    private func render(_ comparison: Comparison, _ values: PhotoAdjustment) async {
        preparing = true
        do {
            try await Task.sleep(for: .milliseconds(100))
            let config = job
            let sheet = try await Task.detached(priority: .userInitiated) {
                let image = try comparison.sheet(values, config)
                guard let plan = config.color else { return image }
                return try ColorEngine(plan).proof(image)
            }.value
            guard !Task.isCancelled else { return }
            image = sheet
            preparing = false
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription; preparing = false; image = nil }
        }
    }
    private func send() {
        guard let printer = studio.printer, let comparison, !sending else { return }
        let config = job, edits = edits
        sending = true
        Task {
            defer { sending = false }
            do {
                let number = try await Task.detached(priority: .userInitiated) {
                    try comparison.send(edits, config, printer)
                }.value
                message = "One comparison sheet queued • Job #\(number)"
            } catch { problem = error.localizedDescription }
        }
    }

    private func apply() {
        guard let comparison else { return }
        do {
            var chosen = try comparison.photos(edits)[selection]
            chosen.usesProfileC = studio.profile == .c && selection == 2 && edits == comparison.recommended
            studio.undoAuto[photo.id] = nil
            studio.update(photo.id) { $0 = chosen }
            studio.comparing = false
            studio.notice = "Selected \(comparison.labels[selection]) for this photo"
        } catch { problem = error.localizedDescription }
    }

    private func panel(_ comparison: Comparison) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Caption("Use for this photo")
            ForEach(0..<3, id: \.self) { i in
                Button { selection = i } label: {
                    HStack {
                        Image(systemName: selection == i ? "checkmark.circle.fill" : "circle")
                        Text(comparison.labels[i]).fontWeight(.medium)
                        Spacer()
                    }.frame(height: 22).foregroundStyle(selection == i ? Color.mintInk : .white)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider()
            Caption("Adjust version C")
            Level(title: "Shadows", value: $edits.shadows, range: 0...45)
            Level(title: "Contrast", value: $edits.contrast, range: -25...30)
            Level(title: "Vibrance", value: $edits.vibrance, range: -30...55)
            Level(title: "Yellow", value: $edits.yellow, range: -40...60)
            HStack {
                Button("Auto") { edits = comparison.recommended; selection = 2 }
                Button("Vivid yellow") { edits = .rich; selection = 2 }
                Button("Reset") { edits = .init(); selection = 2 }
            }.controlSize(.small)
            Text("Auto checks the brightness of this photo. Vivid yellow is a separate preset. Neither changes your ICC profile.")
                .font(.system(size: 12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Use \(["A","B","C"][selection]) for This Photo", action: apply)
                .buttonStyle(ActionStyle(primary: true, height: 36)).disabled(preparing || image == nil)
        }
        .padding(18).frame(width: 282).background(Color.panel)
        .onChange(of: edits) { _,_ in selection = 2; message = "" }
        .task(id: edits) { await render(comparison, edits) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Compare Prints").font(.system(size: 18, weight: .bold))
                Text(photo.url.lastPathComponent).foregroundStyle(Color.quiet).lineLimit(1).truncationMode(.middle)
                Spacer()
                if preparing && comparison != nil { ProgressView().controlSize(.small) }
                Button("Cancel") { studio.comparing = false }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 20).frame(height: 52).background(Color.panel)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().shadow(radius: 8)
                        Text(job.color == nil ? "Sheet preview" : "Estimated print · One labeled sheet")
                            .font(.caption).foregroundStyle(Color.quiet)
                    } else if problem == nil {
                        ProgressView("Preparing three versions…")
                    }
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                if let comparison { panel(comparison) }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary).lineLimit(1)
                    Text(message.isEmpty ? "Your batch stays separate. Print one sheet to compare A, B and C." : message)
                        .font(.caption).foregroundStyle(message.isEmpty ? Color.quiet : .mintInk)
                }
                Spacer()
                Button { confirm = true } label: { Label("Print 1 Comparison…", systemImage: "printer") }
                    .buttonStyle(ActionStyle(height: 36)).disabled(studio.needsSetup || image == nil || preparing)
            }.padding(.horizontal,20).frame(height: 61).background(Color.panel)
        }
        .frame(width: 940, height: 615).background(Color.deep).tint(Color.mintInk)
        .disabled(sending).interactiveDismissDisabled(sending)
        .task { await load() }
        .alert("Print one labeled comparison?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Print Sheet") { send() }
        } message: {
            Text("\(photo.url.lastPathComponent)\n\(summary)\n\(studio.printer?.name ?? "DS620A")\n\nAll three versions will print on a single sheet.")
        }
        .alert("Compare Prints", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil; if comparison == nil { studio.comparing = false } }
        } message: { Text(problem ?? "") }
    }
}
