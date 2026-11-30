import AppKit
import DiskAtlasCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch model.screen {
                case .home:
                    VolumesHomeView(model: model)
                case .map:
                    HSplitView {
                        SunburstCanvasView(model: model)
                            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                        SideListView(model: model)
                            .frame(minWidth: 270, idealWidth: 320, maxWidth: 420, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Non-intrusive toast banner
            if let toast = model.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(WindowChromeConfigurator())
        .toolbar {
            if model.screen == .map {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        model.goHome()
                    } label: {
                        Label("Disks", systemImage: "internaldrive")
                    }
                    .help("All Volumes & Folders (⌘1)")

                    Button {
                        model.goBack()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .disabled(!model.canGoBack)
                    .help("Back (⌘[)")

                    Button {
                        model.goForward()
                    } label: {
                        Label("Forward", systemImage: "chevron.right")
                    }
                    .disabled(!model.canGoForward)
                    .help("Forward (⌘])")

                    Button {
                        model.goUp()
                    } label: {
                        Label("Enclosing Folder", systemImage: "arrow.up")
                    }
                    .disabled(!model.canGoUp)
                    .help("Enclosing Folder (⌘↑)")
                }

                ToolbarItem(placement: .principal) {
                    BreadcrumbTrailView(model: model)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    if model.isScanning {
                        ScanProgressPill(model: model)
                    }
                    ScanActionsMenu(model: model)
                }
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        model.refreshVolumes()
                    } label: {
                        Label("Refresh Disks", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh Disks")

                    Button {
                        model.chooseFolderToScan()
                    } label: {
                        Label("Scan Folder…", systemImage: "folder.badge.plus")
                    }
                    .help("Scan Folder… (⌘O)")
                }
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.toastMessage)
        .sheet(isPresented: $model.showingHiddenSpaceSheet) {
            HiddenSpaceSheet(model: model)
        }
        .preferredColorScheme(.dark)
    }
}

/// Blends the macOS unified toolbar seamlessly with DiskAtlas's dark slate surface.
private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configure(window: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(window: nsView.window)
        }
    }

    private func configure(window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.backgroundColor = NSColor(srgbRed: 0.133, green: 0.141, blue: 0.160, alpha: 1.0)
    }
}
