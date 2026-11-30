import AppKit
import DiskAtlasCore
import SwiftUI

final class DiskAtlasAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@main
struct DiskAtlasApp: App {
    @NSApplicationDelegateAdaptor(DiskAtlasAppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("DiskAtlas") {
            ContentView(model: model)
                .frame(minWidth: 820, minHeight: 560)
                .onAppear {
                    // Support passing a folder path on the CLI: DiskAtlas /path/to/folder
                    if let arg = CommandLine.arguments.dropFirst().first,
                       !arg.hasPrefix("-"),
                       FileManager.default.fileExists(atPath: (arg as NSString).expandingTildeInPath) {
                        let url = URL(fileURLWithPath: (arg as NSString).expandingTildeInPath)
                        model.openOrScanFolder(url: url)
                    }
                }
        }
        .defaultSize(width: 1080, height: 700)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Folder…") {
                    model.chooseFolderToScan()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Divider()

                Button("All Disks") {
                    model.goHome()
                }
                .keyboardShortcut("1", modifiers: [.command])
            }

            CommandMenu("Navigate") {
                Button("Back") {
                    model.goBack()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!model.canGoBack)

                Button("Forward") {
                    model.goForward()
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!model.canGoForward)

                Button("Enclosing Folder") {
                    model.goUp()
                }
                .keyboardShortcut(.upArrow, modifiers: [.command])
                .disabled(!model.canGoUp)

                Divider()

                Button("Quick Rescan") {
                    if let root = model.activeCache?.root {
                        model.startScan(path: root, quick: true)
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(model.activeCache == nil || model.isScanning)

                Button("Full Rescan") {
                    if let root = model.activeCache?.root {
                        model.startScan(path: root, quick: false)
                    }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.activeCache == nil || model.isScanning)

                Button("Hidden Space & Snapshots…") {
                    model.showingHiddenSpaceSheet = true
                }
                .keyboardShortcut("i", modifiers: [.command])
                .disabled(model.activeSummary == nil)
            }
        }
    }
}
