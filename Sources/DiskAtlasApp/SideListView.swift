import DiskAtlasCore
import SwiftUI

struct SideListView: View {
    @Bindable var model: AppModel

    private let panelBackground = Color(red: 0.125, green: 0.132, blue: 0.150)

    var body: some View {
        VStack(spacing: 0) {
            if model.smallerObjectsPath != nil {
                smallerObjectsDrilldownView()
            } else {
                mainSummaryListView()
            }
        }
        .background(panelBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(width: 1)
        }
    }

    // MARK: - Main Inspector List

    private func mainSummaryListView() -> some View {
        VStack(spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.activeDisplayTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 8)

                    if let layout = model.layout {
                        Text(DiskFormat.humanBytes(layout.totalBytes))
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }

                if let view = model.currentView {
                    HStack(spacing: 8) {
                        if view.tree.fileCount > 0 {
                            Text("\(DiskFormat.countString(UInt64(view.tree.fileCount))) files")
                        }
                        Text("·")
                        Text("Scanned \(DiskFormat.relativeAge(from: view.scannedAt))")
                        Spacer()
                        Button {
                            model.rescanSubtree(model.currentPath)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.55))
                        .help("Rescan this folder and update map")
                        .disabled(model.isScanning)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.50))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider().overlay(.white.opacity(0.08))

            // Scrollable children list
            ScrollView {
                LazyVStack(spacing: 2) {
                    if let layout = model.layout {
                        ForEach(layout.topLevelNodes) { node in
                            let color = layout.topLevelColors[node.id]?.swiftUIColor
                                ?? fallbackColor(for: node.kind)
                            sideListRow(node: node, dotColor: color)
                        }
                    } else if model.isScanning {
                        VStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Scanning items…")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }

            // Storage footer (free space & free + purgeable)
            if let summary = model.activeSummary {
                storageFooter(summary: summary)
            }
        }
    }

    private func sideListRow(node: ViewNode, dotColor: Color) -> some View {
        let isHovered = model.hoveredNodeID == node.id
        let isHiddenRow = node.kind == .hidden
        let isMutedRow = node.kind == .smaller || node.kind == .small

        return Button {
            model.handleNodeClick(node)
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7.5, height: 7.5)

                Text(displayRowTitle(node))
                    .font(.system(size: 13, weight: isHovered ? .semibold : .regular))
                    .foregroundStyle(
                        isHiddenRow ? Color(red: 0.78, green: 0.50, blue: 0.86) :
                        isMutedRow ? .white.opacity(0.55) :
                        .white.opacity(0.92)
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)

                if node.kind == .package {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.45))
                } else if node.isCloudOnly {
                    Image(systemName: "icloud")
                        .font(.system(size: 10))
                        .foregroundStyle(.cyan.opacity(0.75))
                } else if node.kind == .restricted {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange.opacity(0.75))
                }

                Spacer(minLength: 8)

                Text(DiskFormat.humanBytes(node.size))
                    .font(.system(size: 13, weight: isHovered ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isMutedRow ? .white.opacity(0.55) : .white.opacity(0.85))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? .white.opacity(0.11) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                model.hoveredNodeID = node.id
            } else if model.hoveredNodeID == node.id {
                model.hoveredNodeID = nil
            }
        }
        .contextMenu {
            nodeContextMenu(node: node)
        }
    }

    private func displayRowTitle(_ node: ViewNode) -> String {
        switch node.kind {
        case .smaller:
            return "smaller objects…"
        case .small:
            return "small files (\(DiskFormat.countString(UInt64(node.itemCount))))"
        default:
            return node.name
        }
    }

    private func fallbackColor(for kind: NodeKind) -> Color {
        switch kind {
        case .hidden: return Color(red: 0.56, green: 0.34, blue: 0.62)
        case .otherVolumes: return Color(red: 0.42, green: 0.44, blue: 0.68)
        case .smaller, .small: return Color.white.opacity(0.32)
        case .restricted: return Color.orange.opacity(0.7)
        default: return Color.white.opacity(0.5)
        }
    }

    @ViewBuilder
    private func nodeContextMenu(node: ViewNode) -> some View {
        if node.kind == .dir || node.kind == .package {
            Button {
                model.navigateTo(node.path)
            } label: {
                Label("Zoom Into Folder", systemImage: "plus.magnifyingglass")
            }
        }
        if node.kind == .package {
            let isExpanded = model.expandedPackages.contains(node.path)
            Button {
                model.togglePackageExpansion(node.path)
            } label: {
                Label(isExpanded ? "Collapse Package on Map" : "Expand Package on Map", systemImage: "shippingbox")
            }
        }
        if node.kind == .smaller || node.kind == .small {
            Button {
                model.openSmallerObjects(for: node.path)
            } label: {
                Label("Show All Items…", systemImage: "list.bullet")
            }
        }
        if node.kind == .hidden || node.kind == .otherVolumes || node.kind == .restricted {
            Button {
                model.showingHiddenSpaceSheet = true
            } label: {
                Label("Inspect Hidden Space…", systemImage: "eye")
            }
        }
        if !node.kind.isSpecial || node.kind == .restricted {
            Divider()
            Button {
                model.revealInFinder(node.path)
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            Button {
                model.copyToClipboard(VolumeInspector.displayPath(node.path), toast: "Copied path")
            } label: {
                Label("Copy Path", systemImage: "doc.on.doc")
            }
            Button {
                model.openInTerminal(node.path)
            } label: {
                Label("Open in Terminal", systemImage: "terminal")
            }
            Divider()
            Button {
                model.rescanSubtree(node.path)
            } label: {
                Label("Rescan Folder", systemImage: "arrow.clockwise")
            }
        }
    }

    // MARK: - Storage Footer (Free / Purgeable + Continuous Hue Bar)

    private func storageFooter(summary: VolumeSummary) -> some View {
        let usedFraction = summary.total > 0 ? Double(summary.used) / Double(summary.total) : 0
        let gaugeColor = AtlasColor.usageGauge(fraction: usedFraction).swiftUIColor

        return VStack(spacing: 8) {
            Divider().overlay(.white.opacity(0.08))

            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(.white.opacity(0.75))
                        .frame(width: 6.5, height: 6.5)
                    Text("free space")
                        .foregroundStyle(.white.opacity(0.62))
                    Spacer()
                    Text(DiskFormat.humanBytes(summary.free))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.78))
                }
                .font(.system(size: 12.5))

                HStack(spacing: 8) {
                    Text("~")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 6.5)
                    Text("free + purgeable")
                        .foregroundStyle(.white.opacity(0.52))
                    Spacer()
                    Text(DiskFormat.humanBytes(summary.freePlusPurgeable))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.68))
                }
                .font(.system(size: 12.5))

                // Continuous-hue fill bar
                GeometryReader { barGeo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.white.opacity(0.08))
                        Capsule()
                            .fill(gaugeColor)
                            .frame(width: max(4, barGeo.size.width * min(1, max(0, usedFraction))))
                    }
                }
                .frame(height: 5)
                .padding(.top, 4)

                HStack {
                    Text(String(format: "%.0f%% used of %@", usedFraction * 100, DiskFormat.humanBytes(summary.total)))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.45))

                    Spacer()

                    Button {
                        model.showingHiddenSpaceSheet = true
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "info.circle")
                            Text("Space Details")
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
    }

    // MARK: - Expanded "Smaller Objects" Full Folder Listing

    private func smallerObjectsDrilldownView() -> some View {
        let filtered: [ChildEntry]
        if model.smallerObjectsFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filtered = model.smallerObjectsChildren
        } else {
            let q = model.smallerObjectsFilter.lowercased()
            filtered = model.smallerObjectsChildren.filter { $0.name.lowercased().contains(q) }
        }

        let folderLabel = VolumeInspector.displayPath(model.smallerObjectsPath ?? "")

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        model.closeSmallerObjects()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Summary")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text("\(filtered.count) items")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.5))
                }

                Text("All items in \((folderLabel as NSString).lastPathComponent)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Filter items…", text: $model.smallerObjectsFilter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                    if !model.smallerObjectsFilter.isEmpty {
                        Button {
                            model.smallerObjectsFilter = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider().overlay(.white.opacity(0.08))

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filtered) { item in
                        Button {
                            if item.kind.isContainer {
                                model.navigateTo(item.path)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: iconForChild(item.kind))
                                    .font(.system(size: 11))
                                    .foregroundStyle(colorForChild(item.kind))
                                    .frame(width: 14)

                                Text(item.kind == .small ? "small files (\(item.itemCount) under 128 KB)" : item.name)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(item.kind == .small ? .white.opacity(0.55) : .white.opacity(0.9))
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                if item.isCloudOnly {
                                    Image(systemName: "icloud")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.cyan.opacity(0.75))
                                }

                                Spacer(minLength: 6)

                                Text(DiskFormat.humanBytes(item.size))
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.72))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if item.kind.isContainer {
                                Button("Zoom Into Folder") { model.navigateTo(item.path) }
                                Divider()
                            }
                            if item.kind != .small {
                                Button("Reveal in Finder") { model.revealInFinder(item.path) }
                                Button("Copy Path") { model.copyToClipboard(VolumeInspector.displayPath(item.path), toast: "Copied path") }
                                Button("Open in Terminal") { model.openInTerminal(item.path) }
                                Divider()
                                Button("Rescan") { model.rescanSubtree(item.path) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
        }
    }

    private func iconForChild(_ kind: NodeKind) -> String {
        switch kind {
        case .dir: return "folder.fill"
        case .package: return "shippingbox.fill"
        case .file: return "doc.fill"
        case .small, .smaller: return "square.stack.3d.up"
        case .restricted: return "lock.fill"
        case .mount: return "externaldrive.fill"
        default: return "circle.fill"
        }
    }

    private func colorForChild(_ kind: NodeKind) -> Color {
        switch kind {
        case .dir: return .blue.opacity(0.85)
        case .package: return .purple.opacity(0.85)
        case .restricted: return .orange.opacity(0.85)
        case .small, .smaller: return .white.opacity(0.4)
        default: return .white.opacity(0.6)
        }
    }
}
