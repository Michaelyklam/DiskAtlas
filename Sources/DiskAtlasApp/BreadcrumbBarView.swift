import DiskAtlasCore
import SwiftUI

/// Interactive path breadcrumb trail rendered inside the native unified macOS toolbar.
struct BreadcrumbTrailView: View {
    @Bindable var model: AppModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                let crumbs = model.breadcrumbs
                ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, crumb in
                    if idx > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.6))
                    }
                    let isLast = idx == crumbs.count - 1
                    Button {
                        if !isLast {
                            model.navigateTo(crumb.resolvedPath)
                        }
                    } label: {
                        Text(crumb.label)
                            .font(.system(size: 12.5, weight: isLast ? .semibold : .regular))
                            .foregroundStyle(isLast ? .primary : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isLast ? Color.white.opacity(0.08) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isLast)
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(maxWidth: 460)
    }
}

/// Compact live scan progress indicator placed in the unified toolbar while scanning.
struct ScanProgressPill: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 7) {
            ProgressView()
                .controlSize(.mini)
            Text("\(DiskFormat.countString(model.scanProgress.items)) items · \(DiskFormat.humanBytes(model.scanProgress.bytes))")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.9))
            Button {
                model.cancelScan()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .buttonStyle(.plain)
            .help("Cancel Scan")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.blue.opacity(0.24), in: Capsule())
        .overlay(Capsule().strokeBorder(.blue.opacity(0.45), lineWidth: 1))
    }
}

/// Native toolbar menu for rescanning and folder actions.
struct ScanActionsMenu: View {
    @Bindable var model: AppModel

    var body: some View {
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
            Label("Scan", systemImage: "arrow.clockwise")
        }
        .help("Scan & Folder Actions")
    }
}
