import DiskAtlasCore
import SwiftUI

struct BreadcrumbBarView: View {
    @Bindable var model: AppModel

    private let barBackground = Color(red: 0.115, green: 0.122, blue: 0.140)

    var body: some View {
        HStack(spacing: 10) {
            // Home / Volumes picker button
            Button {
                model.goHome()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive")
                        .font(.system(size: 12, weight: .medium))
                    Text("Disks")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.85))
            .help("All Volumes & Folders")

            // Back / Forward / Up controls
            HStack(spacing: 2) {
                navIconButton("chevron.left", enabled: model.canGoBack, help: "Back (⌘[)") {
                    model.goBack()
                }
                navIconButton("chevron.right", enabled: model.canGoForward, help: "Forward (⌘])") {
                    model.goForward()
                }
                navIconButton("arrow.up", enabled: model.canGoUp, help: "Go Up (⌘↑)") {
                    model.goUp()
                }
            }
            .padding(2)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            // Interactive Breadcrumbs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let crumbs = model.breadcrumbs
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.32))
                        }
                        let isLast = idx == crumbs.count - 1
                        Button {
                            if !isLast {
                                model.navigateTo(crumb.resolvedPath)
                            }
                        } label: {
                            Text(crumb.label)
                                .font(.system(size: 12, weight: isLast ? .semibold : .regular))
                                .foregroundStyle(isLast ? .white : .white.opacity(0.65))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(isLast ? .white.opacity(0.09) : .clear)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isLast)
                    }
                }
            }

            Spacer(minLength: 8)

            // Live scan progress indicator when rescanning in background
            if model.isScanning {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("\(DiskFormat.countString(model.scanProgress.items)) items · \(DiskFormat.humanBytes(model.scanProgress.bytes))")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                    Button {
                        model.cancelScan()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help("Cancel Scan")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.blue.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(.blue.opacity(0.45), lineWidth: 1))
            }

            // Rescan & Actions menu
            Menu {
                if let cache = model.activeCache {
                    Button {
                        model.startScan(path: cache.root, quick: true)
                    } label: {
                        Label("Quick Rescan (Changed Folders)", systemImage: "bolt.fill")
                    }
                    .disabled(model.isScanning)

                    Button {
                        model.startScan(path: cache.root, quick: false)
                    } label: {
                        Label("Full Rescan", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isScanning)

                    if model.currentPath != cache.root {
                        Button {
                            model.rescanSubtree(model.currentPath)
                        } label: {
                            Label("Rescan Current Folder", systemImage: "folder.badge.gearshape")
                        }
                        .disabled(model.isScanning)
                    }

                    Divider()
                }

                Button {
                    model.chooseFolderToScan()
                } label: {
                    Label("Scan Another Folder…", systemImage: "folder.badge.plus")
                }

                Button {
                    model.showingHiddenSpaceSheet = true
                } label: {
                    Label("Hidden Space & Snapshots…", systemImage: "eye")
                }

                Divider()

                Button {
                    model.revealInFinder(model.currentPath)
                } label: {
                    Label("Reveal Current Folder in Finder", systemImage: "folder")
                }

                Button {
                    model.openInTerminal(model.currentPath)
                } label: {
                    Label("Open Current Folder in Terminal", systemImage: "terminal")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Scan")
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(barBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 1)
        }
    }

    private func navIconButton(_ icon: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 22)
                .foregroundStyle(enabled ? .white.opacity(0.88) : .white.opacity(0.25))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }
}
