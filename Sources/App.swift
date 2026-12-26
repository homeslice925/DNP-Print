import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static let studio = Studio()
    // Optional local comparison launch. It never submits a print.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--compare"), i+1 < args.count {
            let studio = Self.studio
            studio.openComparison = true
            if args.contains("--high-quality") { studio.settings.quality = .high }
            studio.add([URL(fileURLWithPath: args[i+1])])
            NSApp.activate(ignoringOtherApps: true)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ sender: NSApplication, open urls: [URL]) {
        Self.studio.add(urls.filter(\.isFileURL))
        sender.activate(ignoringOtherApps: true)
    }
}

@main struct DNPPrintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var studio = AppDelegate.studio
    var body: some Scene {
        Window("DNP Print", id: "photos") {
            Workspace(studio: studio)
        }
        .defaultSize(width: 1010, height: 715)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Photos…", action: studio.choose).keyboardShortcut("o")
                    .disabled(studio.busy != nil)
                Button("Save PDF…", action: studio.save).keyboardShortcut("s")
                    .disabled(studio.busy != nil || studio.photos.isEmpty)
                Divider()
                Button("Print…") { studio.confirmPrint = true }.keyboardShortcut("p").disabled(!studio.canPrint)
                Button("Print Color…") { studio.colorLab = true }.keyboardShortcut("k").disabled(studio.busy != nil)
                Button("Printer Setup…") { studio.setup = true }.keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Photos") {
                Button("Previous Photo") { studio.advance(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(studio.photos.count < 2)
                Button("Next Photo") { studio.advance(1) }.keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(studio.photos.count < 2)
                Button("Remove Photo") { if let id = studio.selected { studio.remove(id) } }
                    .keyboardShortcut(.delete, modifiers: []).disabled(studio.photos.isEmpty || studio.busy != nil)
            }
        }
    }
}
