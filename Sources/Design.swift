import SwiftUI

extension Color {
    static let mintInk = Color(red: 0.44, green: 0.91, blue: 0.79)
    static let deep = Color(red: 0.067, green: 0.078, blue: 0.098)
    static let panel = Color(red: 0.118, green: 0.131, blue: 0.158)
    static let quiet = Color(red: 0.66, green: 0.69, blue: 0.74)
    static let line = Color.white.opacity(0.105)
    static let amber = Color(red: 1.0, green: 0.74, blue: 0.39)
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var height: CGFloat = 36
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 15)
            .frame(height: height)
            .foregroundStyle(primary ? Color.deep : .white)
            .background(primary ? Color.mintInk : Color.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.white.opacity(primary ? 0 : 0.09)))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.72 : 1)
    }
}

struct ToolButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(hover ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}

struct Caption: View {
    let title: String
    init(_ text: String) { title = text }
    var body: some View {
        Text(title.uppercased()).font(.system(size: 11, weight: .bold)).tracking(1.15).foregroundStyle(Color.quiet)
    }
}

struct Options<T: Hashable & RawRepresentable>: View where T.RawValue == String {
    let choices: [T]
    @Binding var selection: T
    var height: CGFloat = 31
    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.self) { choice in
                Button { selection = choice } label: {
                    Text(choice.rawValue).font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity)
                        .frame(height: height - 6)
                        .foregroundStyle(selection == choice ? Color.white : Color.quiet)
                        .background(Color.white.opacity(selection == choice ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == choice ? .isSelected : [])
            }
        }.padding(3).background(Color.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 8))
    }
}

// A pair of small landscape prints for the empty photo tray.
struct PrintStack: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.42, green: 0.71, blue: 0.72))
                .frame(width: 122, height: 93).overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.45), lineWidth: 2).padding(7)
                }
                .rotationEffect(.degrees(-14)).offset(x: -17, y: -7)
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.fill(Path(rect), with: .linearGradient(Gradient(colors: [
                    Color(red: 0.22, green: 0.55, blue: 0.74), Color(red: 1, green: 0.58, blue: 0.45),
                    Color(red: 1, green: 0.83, blue: 0.52)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: 58)))
                ctx.fill(Path(ellipseIn: CGRect(x: 67, y: 22, width: 30, height: 30)),
                         with: .color(Color(red: 1, green: 0.89, blue: 0.63)))
                func ridge(_ points: [(CGFloat,CGFloat)], _ color: Color) {
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: size.height))
                    for (x,y) in points { p.addLine(to: CGPoint(x: x, y: y)) }
                    p.addLine(to: CGPoint(x: size.width, y: size.height))
                    p.closeSubpath()
                    ctx.fill(p, with: .color(color))
                }
                ridge([(0,45),(16,33),(30,43),(49,31),(70,50),(88,45),(108,36),(126,44)],
                      Color(red: 0.36, green: 0.35, blue: 0.51))
                ridge([(0,33),(22,46),(39,40),(58,56),(73,61),(90,52),(125,33)],
                      Color(red: 0.09, green: 0.29, blue: 0.34))
                ridge([(0,61),(16,55),(34,57),(58,69),(81,61),(100,51),(125,47)],
                      Color(red: 0.04, green: 0.16, blue: 0.22))
            }
            .frame(width: 122, height: 80).clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(6).padding(.bottom, 7)
            .background(Color(red: 0.99, green: 0.97, blue: 0.92), in: RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.34), radius: 9, y: 5)
            .rotationEffect(.degrees(8)).offset(x: 10, y: 5)
        }.frame(width: 186, height: 136)
    }
}

struct EmptyTray: View {
    @ObservedObject var studio: Studio
    var highlighted: Bool
    var body: some View {
        VStack(spacing: 0) {
            PrintStack().padding(.bottom, 18)
            Text(highlighted ? "Release to add photos" : "Drop photos here")
                .font(.system(size: 25, weight: .semibold))
            Text("JPEG, HEIC, PNG, TIFF and more").foregroundStyle(Color.quiet).padding(.top, 8)
            Button(action: studio.choose) { Label("Choose Photos", systemImage: "plus") }
                .buttonStyle(ActionStyle(primary: true, height: 39)).padding(.top, 24)
            Text("⌘ O").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.quiet).padding(.top, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.mintInk.opacity(highlighted ? 0.09 : 0.013), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(highlighted ? Color.mintInk : Color.white.opacity(0.19),
                                                         style: StrokeStyle(lineWidth: 1.5, dash: [7,6])))
        .padding(26)
    }
}

struct SetupView: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack {
                Image(systemName: "printer.fill").foregroundStyle(Color.mintInk).font(.title2)
                Text("DNP DS620A").font(.title2.bold())
                Spacer()
                ToolButton(icon: "xmark", help: "Close") { studio.setup = false }.keyboardShortcut(.cancelAction)
            }
            if !studio.queues.isEmpty {
                Picker("Print queue", selection: $studio.queueID) {
                    ForEach(studio.queues) { queue in Text(queue.name + "  (" + queue.id + ")").tag(queue.id) }
                }
            }
            if studio.needsSetup {
                if let message = studio.printer?.problem {
                    Text(message).foregroundStyle(Color.amber)
                } else {
                    Text("No DS620 queue found. You can still prepare photos and save a PDF.").foregroundStyle(Color.quiet)
                }
                if !Printer.installed {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1. Install the Mac driver").font(.headline)
                        Text("Disconnect the printer first. Open DNP’s installer and approve the installation with an administrator account.").foregroundStyle(Color.quiet)
                        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion > 15 {
                            Text("DNP lists driver 5.2.7 through macOS 15. Compatibility with this version of macOS is unconfirmed.").font(.callout).foregroundStyle(Color.amber)
                        }
                        HStack {
                            if let package = SetupLinks.package {
                                Button("Open Installer…") { NSWorkspace.shared.open(package) }
                                    .buttonStyle(ActionStyle(primary: true))
                            }
                            Link("DNP downloads ↗", destination: SetupLinks.downloads)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text(Printer.installed ? "Connect the printer" : "2. Connect the printer").font(.headline)
                    Text("Connect by USB and turn it on. If it doesn’t appear, add it in Printers & Scanners using the Dai Nippon Printing DP-DS620 driver.")
                        .foregroundStyle(Color.quiet)
                }
            } else {
                Label("Print queue available", systemImage: "checkmark.circle.fill").foregroundStyle(Color.mintInk)
                Text("Match the selected roll to the paper and ribbon in the printer. The DS620A prints on one side.").foregroundStyle(Color.quiet)
            }
            HStack {
                Button("Printers & Scanners…") { NSWorkspace.shared.open(SetupLinks.preferences) }
                Button("Print Center") { NSWorkspace.shared.open(SetupLinks.center) }
                Spacer()
                Button("Refresh") { studio.scan() }
            }.buttonStyle(ActionStyle(height: 32))
        }
        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        .padding(26).frame(width: 490).background(Color.panel)
    }
}
