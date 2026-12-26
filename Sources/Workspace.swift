import SwiftUI

struct PaperView: NSViewRepresentable {
    let photo: Photo
    let settings: Settings
    func makeNSView(context: Context) -> Paper { Paper() }
    func updateNSView(_ view: Paper, context: Context) {
        if view.photo?.id != photo.id || view.photo?.adjustment != photo.adjustment || view.photo?.cameraJPEG != photo.cameraJPEG || view.settings.color != settings.color {
            view.proof = nil
            view.proofError = false
            if let plan = settings.color {
                do { view.proof = try ColorEngine(plan).proof(photo.preview) }
                catch { view.proofError = true }
            }
        }
        view.photo = photo
        view.settings = settings
        view.needsDisplay = true
    }
    final class Paper: NSView {
        var photo: Photo?
        var proof: CGImage?
        var proofError = false
        var settings = Settings()
        override var isOpaque: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let photo, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let layout = Layout(photo, settings)
            layout.draw(ctx, photo: photo, source: proof ?? photo.preview, page: bounds.size, units: bounds.width/layout.paper.width)
            if proofError {
                ("ICC unavailable · Showing original" as NSString).draw(at: CGPoint(x: 4,y: 4), withAttributes: [.backgroundColor:NSColor.black, .foregroundColor:NSColor.orange])
            }
        }
    }
}

struct Preview: View {
    @ObservedObject var studio: Studio
    let photo: Photo
    @State private var origin: CGPoint?
    var layout: Layout { Layout(photo, studio.settings) }
    private var comparisonTitle: String {
        if photo.usesProfileC { return "Compare Prints…" }
        if studio.profile == .c { return "Override · " + photo.treatment }
        return photo.cameraJPEG || photo.adjustment != PhotoAdjustment() ? photo.treatment : "Compare Prints…"
    }

    private func binding<T>(_ property: WritableKeyPath<Photo,T>, reset: Bool = false) -> Binding<T> {
        Binding(get: { photo[keyPath: property] }, set: { value in
            studio.update(photo.id) { item in
                item[keyPath: property] = value
                if reset { item.center() }
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(photo.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { studio.comparing = true } label: {
                    Label(comparisonTitle, systemImage: "rectangle.split.3x1")
                        .foregroundStyle(Color.mintInk).lineLimit(1)
                }.buttonStyle(.plain).help("Compare and print three labeled versions of this photo")
                Divider().frame(height: 13)
                Text("\(Int(photo.pixels.width)) × \(Int(photo.pixels.height)) px")
                    .foregroundStyle(Color.quiet).font(.caption)
                Divider().frame(height: 13)
                Text("\(min(layout.ppi, 300))\(layout.ppi > 300 ? "+" : "") ppi")
                    .font(.caption.monospacedDigit()).foregroundStyle(layout.ppi < 180 ? Color.amber : .quiet)
                    .help("Image resolution at the selected print size")
                ToolButton(icon: "trash", help: "Remove photo from this job") { studio.remove(photo.id) }
            }.padding(.horizontal, 20).frame(height: 49)
            GeometryReader { proxy in
                let size = layout.paper.contained(in: proxy.size)
                let scale = size.width / layout.paper.width
                PaperView(photo: photo, settings: studio.settings)
                    .frame(width: size.width, height: size.height)
                    .shadow(color: .black.opacity(0.5), radius: 12, y: 5)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .local)
                        .onChanged { value in
                            guard photo.framing == .fill else { return }
                            let start = origin ?? photo.pan
                            if origin == nil { origin = start }
                            func fraction(_ delta: CGFloat, _ travel: CGFloat, _ base: CGFloat) -> CGFloat {
                                guard travel > 0.0001 else { return 0 }
                                return min(1, max(-1, base + delta / (travel * scale)))
                            }
                            let x = fraction(value.translation.width, layout.travel.width, start.x)
                            let y = fraction(-value.translation.height, layout.travel.height, start.y)
                            studio.update(photo.id) { $0.pan = CGPoint(x: x, y: y) }
                        }.onEnded { _ in origin = nil })
                    .onTapGesture(count: 2) { studio.update(photo.id) { $0.center() } }
                    .position(x: proxy.size.width/2, y: proxy.size.height/2)
            }.padding(.horizontal, 30).padding(.vertical, 8)
            HStack(spacing: 8) {
                Label(studio.settings.needsTrim ? "5 × 7 on 6 × 8" : studio.settings.size.rawValue + " in",
                      systemImage: studio.settings.needsTrim ? "scissors" : "rectangle")
                Text("·")
                Text(photo.framing == .fill ? "Drag to reframe" : "Full photo with white margins as needed")
            }.font(.system(size: 12)).foregroundStyle(Color.quiet).frame(height: 33)
            HStack(spacing: 9) {
                Options(choices: Framing.allCases, selection: binding(\.framing, reset: true)).frame(width: 106)
                ToolButton(icon: "rotate.right", help: "Rotate 90° clockwise") {
                    studio.update(photo.id) { $0.turns = ($0.turns + 1) % 4; $0.center() }
                }
                Picker("Orientation", selection: binding(\.orientation, reset: true)) {
                    ForEach(Orientation.allCases, id: \.self) { orientation in
                        Text(orientation.rawValue).tag(orientation)
                    }
                }.labelsHidden().fixedSize().help("Print orientation")
                Divider().frame(height: 18)
                Image(systemName: "minus.magnifyingglass").foregroundStyle(Color.quiet)
                Slider(value: binding(\.zoom), in: 1...3).controlSize(.small)
                    .disabled(photo.framing == .fit).frame(minWidth: 50, maxWidth: 148).help("Zoom to crop")
                Text("\(Int((photo.zoom * 100).rounded()))%").font(.system(size: 11).monospacedDigit())
                    .frame(width: 35).foregroundStyle(Color.quiet)
                ToolButton(icon: "arrow.counterclockwise", help: "Reset zoom and position") {
                    studio.update(photo.id) { $0.center() }
                }
            }
            .padding(.horizontal, 14).frame(height: 50).padding(.bottom, 9)
            Filmstrip(studio: studio)
        }
    }
}

struct Filmstrip: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Caption("\(studio.photos.count) \(studio.photos.count == 1 ? "photo" : "photos")")
                Spacer()
                Button("Clear all") { studio.confirmClear = true }
                    .font(.system(size: 12)).buttonStyle(.plain).foregroundStyle(Color.quiet)
            }
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 9) {
                        ForEach(studio.photos) { item in
                            Button { studio.selected = item.id } label: {
                                Image(decorative: item.preview, scale: 1)
                                    .resizable().scaledToFill().frame(width: 56, height: 56)
                                    .rotationEffect(Angle.degrees(90 * Double(item.turns)))
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .padding(3).overlay(RoundedRectangle(cornerRadius: 8)
                                        .stroke(item.id == studio.selected ? Color.mintInk : .clear, lineWidth: 2))
                                    .opacity(item.id == studio.selected ? 1 : 0.76)
                            }
                            .buttonStyle(.plain).id(item.id).help(item.url.lastPathComponent)
                            .contextMenu { Button("Remove Photo") { studio.remove(item.id) } }
                        }
                        Button { studio.choose() } label: {
                            Image(systemName: "plus").font(.title2).foregroundStyle(Color.quiet)
                                .frame(width: 56, height: 56)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.2), style: StrokeStyle(dash: [4,3])))
                        }.buttonStyle(.plain).help("Add photos")
                    }.padding(.horizontal, 2)
                }
                .frame(height: 67)
                .onChange(of: studio.selected) { _, id in if let id { reader.scrollTo(id) } }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 13)
        .background(Color.white.opacity(0.034)).overlay(alignment: .top) { Divider() }
    }
}

struct PrintControls: View {
    @ObservedObject var studio: Studio
    var config: Settings { studio.settings }

    private func sizeButton(_ size: PrintSize) -> some View {
        let active = config.size == size
        return Button {
            studio.settings.size = size
        } label: {
            VStack(spacing: 9) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(active ? Color.mintInk.opacity(0.18) : Color.white.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(active ? Color.mintInk : .quiet, lineWidth: 1.4))
                        .frame(width: size.inches.width * 4.4, height: size.inches.height * 4.4)
                }.frame(height: 36, alignment: .bottom)
                Text(size.rawValue).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            }
            .frame(maxWidth: .infinity).frame(height: 91)
            .foregroundStyle(active ? Color.mintInk : .white)
            .background(active ? Color.mintInk.opacity(0.09) : .white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Color.mintInk : Color.line, lineWidth: active ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Caption("Print size")
                Spacer()
                Text("inches").font(.caption).foregroundStyle(Color.quiet)
            }.padding(.bottom, 13)
            HStack(spacing: 9) { ForEach(PrintSize.allCases) { sizeButton($0) } }
            HStack {
                Text("Loaded roll").fontWeight(.medium)
                Spacer()
                Picker("Loaded roll", selection: $studio.settings.roll) {
                    ForEach(PrintSize.allCases) { roll in Text(roll.rawValue).tag(roll) }
                }.labelsHidden().frame(width: 109, alignment: .trailing).help("Select the actual paper and ribbon in the DS620A")
            }.padding(.top, 20)
            if config.needsTrim {
                Options(choices: TrimPlacement.allCases, selection: Binding(
                    get: { studio.settings.trimPlacement }, set: studio.setTrimPlacement
                )).padding(.top, 10).help("Position the 5 × 7 print on the 6 × 8 sheet")
            }
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: !config.compatible ? "exclamationmark.triangle" : config.needsTrim ? "scissors" : "checkmark.circle")
                Text(config.guidance).fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 12)).foregroundStyle(config.compatible ? Color.quiet : Color.amber)
                .frame(minHeight: 34, alignment: .topLeading).padding(.top, 9)
            if let printer = studio.printer {
                HStack(spacing: 7) {
                    if let supply = printer.supply {
                        Image(systemName: "rollofpaper").foregroundStyle(Color.quiet)
                        Text(supply.summary(config)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(supply.remaining < 10 || supply.media != config.roll ? Color.amber : Color.mintInk)
                            .help("Last driver report " + supply.date.formatted() + ". The count is in full roll sizes.")
                    } else { Text("Count unavailable").foregroundStyle(Color.quiet) }
                    Spacer()
                    if studio.checkingSupply { ProgressView().controlSize(.small).frame(width:30,height:30) }
                    else {
                        ToolButton(icon: "arrow.clockwise", help: "Ask the DS620A for the remaining print count") {
                            studio.refreshSupply()
                        }.disabled(!printer.canQuery)
                    }
                }.frame(height:30)
                if let supply = printer.supply, supply.media == .large, config.size == .small {
                    Text("Up to about \(2 * supply.remaining) small prints").font(.caption).foregroundStyle(Color.quiet)
                }
            }
            Divider().padding(.vertical, 12)
            Caption("Print options").padding(.bottom, 16)
            VStack(spacing: 15) {
                HStack {
                    Text("Finish")
                    Spacer()
                    Picker("Finish", selection: $studio.settings.finish) {
                        ForEach(Finish.allCases, id: \.self) { finish in Text(finish.rawValue).tag(finish) }
                    }.labelsHidden().frame(width: 139, alignment: .trailing)
                }
                HStack {
                    Text("Quality")
                    Spacer()
                    Picker("Quality", selection: $studio.settings.quality) {
                        ForEach(Quality.allCases, id: \.self) { quality in Text(quality.rawValue).tag(quality) }
                    }.labelsHidden().frame(width: 139, alignment: .trailing).help("Standard 300 × 300 dpi · High 300 × 600 dpi")
                }
                HStack {
                    Text("Copies per photo")
                    Spacer()
                    HStack(spacing: 3) {
                        ToolButton(icon: "minus", help: "One fewer copy") { studio.settings.copies -= 1 }.disabled(config.copies == 1)
                        Text("\(config.copies)").monospacedDigit().fontWeight(.semibold).frame(width: 32)
                        ToolButton(icon: "plus", help: "One more copy") { studio.settings.copies += 1 }.disabled(config.copies >= 99)
                    }.padding(2).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                }
            }
            Spacer(minLength: 18)
            Divider()
            HStack {
                Text(studio.total == 1 ? "1 print" : "\(studio.total) prints").font(.headline)
                Spacer()
                Label("Single-sided", systemImage: "doc").font(.system(size: 12)).foregroundStyle(Color.quiet)
            }.padding(.vertical, 15)
            if studio.needsSetup {
                Button { studio.setup = true } label: {
                    Label("Set Up Printer…", systemImage: "printer").frame(maxWidth: .infinity)
                }.buttonStyle(ActionStyle(primary: true, height: 42))
            } else {
                Button { studio.confirmPrint = true } label: {
                    Label(studio.printLabel, systemImage: "printer.fill").frame(maxWidth: .infinity)
                }.buttonStyle(ActionStyle(primary: true, height: 42)).disabled(!studio.canPrint)
            }
            Button(action: studio.save) {
                Label("Save PDF…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle(height: 37)).disabled(studio.photos.isEmpty).padding(.top, 9)
        }.padding(23).frame(width: 309).background(Color.panel)
    }
}

struct Workspace: View {
    @ObservedObject var studio: Studio
    @State private var targeted = false
    let refresh = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    private var profileTitle: String {
        switch studio.profile {
        case .c: return "Profile · C"
        case .icc: return "Print Color · ICC"
        case .printer: return "Print Color…"
        }
    }

    var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.stack.fill").font(.system(size: 23)).symbolRenderingMode(.hierarchical).foregroundStyle(Color.mintInk)
            Text("DNP Print").font(.system(size: 18, weight: .bold))
            if !studio.photos.isEmpty {
                Button(action: studio.choose) { Label("Add Photos", systemImage: "plus") }
                    .buttonStyle(ActionStyle(height: 31)).padding(.leading, 8)
            }
            if !studio.photos.isEmpty && studio.profile != .c {
                if studio.undoAuto.isEmpty {
                    Button(action: studio.autoDark) { Label("Fix Dark Photos", systemImage: "sun.max") }
                        .buttonStyle(ActionStyle(height: 31)).help("Adjust dark photos in this batch. Brighter photos and manual edits stay as they are.")
                } else {
                    Button(action: studio.undoDark) { Label("Undo Dark Fix", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(ActionStyle(height: 31))
                }
            }
            Spacer()
            Button { studio.colorLab = true } label: {
                Label(profileTitle, systemImage: "paintpalette.fill")
                    .foregroundStyle(studio.settings.color == nil ? Color.white : Color.mintInk)
            }.buttonStyle(ActionStyle(height: 31)).help("Print Color · Choose a profile or print a test chart")
            Divider().frame(height: 20)
            Button { studio.setup = true } label: {
                HStack(spacing: 8) {
                    Circle().fill(studio.needsSetup ? Color.amber : .mintInk).frame(width: 7, height: 7)
                    Text("DS620A").fontWeight(.semibold)
                    Text(studio.needsSetup ? (studio.printer == nil ? "Not set up" : "Check printer") : "Queue available")
                        .foregroundStyle(Color.quiet)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.quiet)
                }.padding(.vertical, 8).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Printer setup and status")
        }.padding(.horizontal, 23).frame(height: 60).background(Color.panel)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                ZStack {
                    if let photo = studio.current {
                        Preview(studio: studio, photo: photo)
                        if targeted {
                            RoundedRectangle(cornerRadius: 14).stroke(Color.mintInk, lineWidth: 3)
                                .padding(9).allowsHitTesting(false)
                        }
                    } else { EmptyTray(studio: studio, highlighted: targeted) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                PrintControls(studio: studio)
            }
        }
        .frame(minWidth: 870, minHeight: 655)
        .background(Color.deep)
        .disabled(studio.busy != nil)
        .overlay { if let busy = studio.busy {
            ZStack {
                Color.black.opacity(0.4)
                HStack(spacing: 12) { ProgressView().controlSize(.small); Text(busy) }
                    .padding(22).background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
            }
        }}
        .overlay(alignment: .top) {
            if let text = studio.notice {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mintInk)
                    Text(text).lineLimit(1)
                    ToolButton(icon: "xmark", help: "Dismiss") { studio.notice = nil }
                }.padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 4)
                    .background(Color.panel, in: Capsule()).shadow(radius: 6).padding(.top, 64)
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { studio.notice = nil }
                    }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            studio.add(files)
            return !files.isEmpty
        } isTargeted: { targeted = $0 }
        .sheet(isPresented: $studio.comparing) {
            if let photo = studio.current { ComparisonView(studio: studio, photo: photo) }
        }
        .sheet(isPresented: $studio.colorLab) { ColorLab(studio: studio) }
        .sheet(isPresented: $studio.setup) { SetupView(studio: studio) }
        .alert("DNP Print", isPresented: Binding(get: { studio.errorText != nil }, set: { if !$0 { studio.errorText = nil } })) {
            Button("OK") { studio.errorText = nil }
        } message: { Text(studio.errorText ?? "") }
        .alert("Send \(studio.total) \(studio.total == 1 ? "print" : "prints")?", isPresented: $studio.confirmPrint) {
            Button("Cancel", role: .cancel) {}
            Button("Print") { studio.output() }
        } message: { Text(studio.confirmation) }
        .alert("Clear this batch?", isPresented: $studio.confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { studio.clear() }
        } message: { Text("Removes the photos and their crops from this window. Your files stay on disk.") }
        .onChange(of: studio.confirmPrint) { _, show in if !show { studio.processPending() } }
        .onChange(of: studio.settings.roll) { _, roll in UserDefaults.standard.set(roll.rawValue, forKey: "mediaRoll") }
        .onAppear { studio.scan() }
        .onReceive(refresh) { _ in studio.scan() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in studio.scan() }
        .tint(Color.mintInk).preferredColorScheme(.dark)
    }
}
