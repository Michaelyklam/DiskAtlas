import DiskAtlasCore
import SwiftUI

struct SunburstCanvasView: View {
    @Bindable var model: AppModel

    private let canvasBackground = Color(red: 0.145, green: 0.153, blue: 0.173)

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radiusBudget = min(size.width, size.height) * 0.455
            let scale = max(0.3, radiusBudget / SunburstLayout.maxOuterRadius)

            ZStack {
                canvasBackground

                if let layout = model.layout {
                    sunburstCanvas(layout: layout, center: center, scale: scale)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let pt):
                                updateHover(point: pt, center: center, scale: scale, layout: layout)
                            case .ended:
                                model.hoveredNodeID = nil
                                model.isHoveringCenter = false
                            }
                        }
                        .onTapGesture { location in
                            handleTap(point: location, center: center, scale: scale, layout: layout)
                        }
                        .contextMenu {
                            segmentContextMenu()
                        }

                    centerHUD(layout: layout, scale: scale)
                        .position(center)
                        .allowsHitTesting(false)

                    // Floating hover pill at bottom-left / bottom-center of canvas
                    if let hovered = model.hoveredSegment {
                        VStack {
                            Spacer()
                            hoverCaptionPill(segment: hovered)
                                .padding(.bottom, 18)
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity.animation(.easeOut(duration: 0.12)))
                    }
                } else if model.isScanning {
                    scanningPlaceholderView()
                } else {
                    emptyPlaceholderView()
                }
            }
        }
    }

    // MARK: - Canvas Rendering

    private func sunburstCanvas(layout: SunburstLayout, center: CGPoint, scale: Double) -> some View {
        let hoveredID = model.hoveredNodeID
        let hoveredSeg = hoveredID.flatMap { layout.segmentByID[$0] }
        let hoveredPath = hoveredSeg?.node.path

        return Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, _ in
            // Subtle ambient radial halo behind the sunburst
            let outerR = SunburstLayout.maxOuterRadius * scale
            let ringBackdrop = Path(ellipseIn: CGRect(
                x: center.x - outerR * 0.74,
                y: center.y - outerR * 0.74,
                width: outerR * 1.48,
                height: outerR * 1.48
            ))
            context.fill(ringBackdrop, with: .color(.black.opacity(0.14)))

            for seg in layout.segments {
                let path = annularSectorPath(
                    center: center,
                    innerR: seg.innerRadius * scale,
                    outerR: seg.outerRadius * scale,
                    startAngle: seg.startAngle,
                    endAngle: seg.endAngle,
                    rounded: layout.exposedCorners[seg.id] ?? []
                )

                let isExactHover = (seg.id == hoveredID)
                let isRelated: Bool
                if let hp = hoveredPath, let hs = hoveredSeg {
                    isRelated = isExactHover
                        || (seg.node.path.hasPrefix(hp + "/") && !hs.node.kind.isSpecial)
                        || (hp.hasPrefix(seg.node.path + "/") && !seg.node.kind.isSpecial)
                } else {
                    isRelated = true
                }

                let fillOpacity: Double
                if hoveredID == nil {
                    fillOpacity = 1.0
                } else if isExactHover {
                    fillOpacity = 1.0
                } else if isRelated {
                    fillOpacity = 0.92
                } else {
                    fillOpacity = 0.62
                }

                let baseColor = seg.color.swiftUIColor
                context.fill(path, with: .color(baseColor.opacity(fillOpacity)))

                // Subtle dark angular separator between neighboring wedges
                let seamWidth: CGFloat = max(0.7, 1.3 - CGFloat(seg.depth - 1) * 0.08)
                context.stroke(path, with: .color(canvasBackground), lineWidth: seamWidth)
            }

            // Draw bright highlight outline on top of hovered segment so seams don't clip it
            if let hs = hoveredSeg {
                let path = annularSectorPath(
                    center: center,
                    innerR: hs.innerRadius * scale,
                    outerR: hs.outerRadius * scale,
                    startAngle: hs.startAngle,
                    endAngle: hs.endAngle,
                    rounded: layout.exposedCorners[hs.id] ?? []
                )
                context.fill(path, with: .color(.white.opacity(0.14)))
                context.stroke(path, with: .color(.white.opacity(0.92)), lineWidth: max(1.2, 2.0 - CGFloat(hs.depth - 1) * 0.1))
            }

            // Center hole disk
            let holeR = SunburstLayout.centerRadius * scale
            let centerCircle = Path(ellipseIn: CGRect(
                x: center.x - holeR,
                y: center.y - holeR,
                width: holeR * 2,
                height: holeR * 2
            ))
            context.fill(centerCircle, with: .color(canvasBackground))
            if model.isHoveringCenter && model.canGoUp {
                context.fill(centerCircle, with: .color(.white.opacity(0.08)))
                context.stroke(centerCircle, with: .color(.white.opacity(0.45)), lineWidth: 1.5)
            }
        }
    }

    private func annularSectorPath(
        center: CGPoint,
        innerR: Double,
        outerR: Double,
        startAngle: Double,
        endAngle: Double,
        rounded: SunburstLayout.OuterCorners = []
    ) -> Path {
        let sweep = endAngle - startAngle
        var p = Path()
        if sweep >= (Double.pi * 2.0 - 0.0005) {
            // Draw full annulus as two halves to avoid degenerate arc
            let mid = startAngle + Double.pi
            p.addArc(center: center, radius: outerR, startAngle: .radians(startAngle), endAngle: .radians(mid), clockwise: false)
            p.addArc(center: center, radius: outerR, startAngle: .radians(mid), endAngle: .radians(endAngle), clockwise: false)
            p.addArc(center: center, radius: innerR, startAngle: .radians(endAngle), endAngle: .radians(mid), clockwise: true)
            p.addArc(center: center, radius: innerR, startAngle: .radians(mid), endAngle: .radians(startAngle), clockwise: true)
            p.closeSubpath()
            return p
        }

        let r = rounded.isEmpty ? 0 : cornerRadius(innerR: innerR, outerR: outerR, sweep: sweep)
        let roundStart = rounded.contains(.start) && r >= 0.5
        let roundEnd = rounded.contains(.end) && r >= 0.5

        func polar(_ radius: Double, _ angle: Double) -> CGPoint {
            CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
        let halfPi = Double.pi / 2
        // A fillet touching the outer arc has its center at radius outerR - r,
        // offset by dO from the radial edge it also touches.
        let oc = outerR - r
        let dO = r > 0 ? asin(min(1, r / oc)) : 0

        p.move(to: polar(innerR, startAngle))
        if roundStart {
            p.addArc(center: polar(oc, startAngle + dO), radius: r,
                     startAngle: .radians(startAngle - halfPi), endAngle: .radians(startAngle + dO), clockwise: false)
        }
        p.addArc(center: center, radius: outerR,
                 startAngle: .radians(roundStart ? startAngle + dO : startAngle),
                 endAngle: .radians(roundEnd ? endAngle - dO : endAngle),
                 clockwise: false)
        if roundEnd {
            p.addArc(center: polar(oc, endAngle - dO), radius: r,
                     startAngle: .radians(endAngle - dO), endAngle: .radians(endAngle + halfPi), clockwise: false)
        }
        p.addArc(center: center, radius: innerR, startAngle: .radians(endAngle), endAngle: .radians(startAngle), clockwise: true)
        p.closeSubpath()
        return p
    }

    /// Fillet radius for an outer corner: scales with ring thickness, then shrinks on
    /// thin slivers so a fillet never reaches the opposite radial edge.
    private func cornerRadius(innerR: Double, outerR: Double, sweep: Double) -> Double {
        let thickness = outerR - innerR
        let halfSin = sin(sweep * 0.5)
        // asin(r / (outerR - r)) <= sweep / 2
        return max(0, min(6.0, thickness * 0.3, outerR * halfSin / (1 + halfSin)))
    }

    // MARK: - Center HUD

    private func centerHUD(layout: SunburstLayout, scale: Double) -> some View {
        let diameter = SunburstLayout.centerRadius * 2.0 * scale
        let hovered = model.hoveredSegment

        return VStack(spacing: 2) {
            if model.isHoveringCenter && model.canGoUp {
                Image(systemName: "arrow.uturn.up")
                    .font(.system(size: max(12, 14 * scale), weight: .semibold))
                    .foregroundStyle(.white)
                Text("Go Up")
                    .font(.system(size: max(9, 10 * scale), weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            } else if let seg = hovered {
                let parts = splitSize(DiskFormat.humanBytes(seg.node.size))
                Text(parts.number)
                    .font(.system(size: max(12, 16 * scale), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(parts.unit)
                    .font(.system(size: max(10, 12 * scale), weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                let parts = splitSize(DiskFormat.humanBytes(layout.totalBytes))
                Text(parts.number)
                    .font(.system(size: max(13, 17 * scale), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(parts.unit)
                    .font(.system(size: max(10, 13 * scale), weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: diameter * 0.86, height: diameter * 0.86)
        .multilineTextAlignment(.center)
    }

    private func splitSize(_ formatted: String) -> (number: String, unit: String) {
        let comps = formatted.split(separator: " ", maxSplits: 1)
        if comps.count == 2 {
            return (String(comps[0]), String(comps[1]))
        }
        return (formatted, "")
    }

    // MARK: - Hover Caption Pill

    private func hoverCaptionPill(segment: SunburstSegment) -> some View {
        let pct = segment.shareOfCenter * 100.0
        let pctStr = pct >= 10 ? String(format: "%.0f%%", pct) : String(format: "%.1f%%", pct)

        return HStack(spacing: 8) {
            Circle()
                .fill(segment.color.swiftUIColor)
                .frame(width: 9, height: 9)

            Text(segment.node.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)

            if segment.node.kind == .package {
                badge("Package", icon: "shippingbox")
            } else if segment.node.isCloudOnly {
                badge("Cloud", icon: "icloud")
            } else if segment.node.kind == .restricted {
                badge("Restricted", icon: "lock.fill")
            } else if segment.node.kind == .smaller || segment.node.kind == .small {
                Text("\(DiskFormat.countString(UInt64(segment.node.itemCount))) items")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }

            Divider()
                .frame(height: 12)
                .overlay(.white.opacity(0.2))

            Text(DiskFormat.humanBytes(segment.node.size))
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)

            Text("(\(pctStr))")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .frame(maxWidth: 520)
    }

    private func badge(_ text: String, icon: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(.white.opacity(0.1), in: Capsule())
    }

    // MARK: - Interaction Helpers

    private func updateHover(point: CGPoint, center: CGPoint, scale: Double, layout: SunburstLayout) {
        let hit = layout.hitTest(dx: point.x - center.x, dy: point.y - center.y, scale: scale)
        switch hit {
        case .center:
            model.isHoveringCenter = true
            model.hoveredNodeID = nil
        case .segment(let seg):
            model.isHoveringCenter = false
            model.hoveredNodeID = seg.id
        case .outside:
            model.isHoveringCenter = false
            model.hoveredNodeID = nil
        }
    }

    private func handleTap(point: CGPoint, center: CGPoint, scale: Double, layout: SunburstLayout) {
        let hit = layout.hitTest(dx: point.x - center.x, dy: point.y - center.y, scale: scale)
        switch hit {
        case .center:
            if model.canGoUp {
                model.goUp()
            }
        case .segment(let seg):
            model.handleNodeClick(seg.node)
        case .outside:
            break
        }
    }

    @ViewBuilder
    private func segmentContextMenu() -> some View {
        if let seg = model.hoveredSegment {
            let node = seg.node
            if node.kind == .dir || node.kind == .package {
                Button {
                    model.navigateTo(node.path)
                } label: {
                    Label("Zoom Into \"\(node.name)\"", systemImage: "plus.magnifyingglass")
                }
            }
            if node.kind == .package {
                let isExpanded = model.expandedPackages.contains(node.path)
                Button {
                    model.togglePackageExpansion(node.path)
                } label: {
                    Label(isExpanded ? "Collapse Package on Map" : "Expand Package Contents on Map", systemImage: "shippingbox")
                }
            }
            if node.kind == .smaller || node.kind == .small {
                Button {
                    model.openSmallerObjects(for: node.path)
                } label: {
                    Label("Show All Items in Side List", systemImage: "list.bullet")
                }
            }
            if node.kind == .hidden || node.kind == .otherVolumes || node.kind == .restricted {
                Button {
                    model.showingHiddenSpaceSheet = true
                } label: {
                    Label("Inspect Hidden Space & Snapshots…", systemImage: "eye")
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
                    Label("Rescan \"\(node.name)\"", systemImage: "arrow.clockwise")
                }
            }
        } else if model.canGoUp {
            Button {
                model.goUp()
            } label: {
                Label("Go Up One Level", systemImage: "arrow.uturn.up")
            }
        }
    }

    // MARK: - Scanning & Empty States

    private func scanningPlaceholderView() -> some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.08), lineWidth: 12)
                    .frame(width: 160, height: 160)
                ProgressView()
                    .controlSize(.large)
                    .scaleEffect(1.3)
            }

            VStack(spacing: 6) {
                Text(model.scanProgress.state == .finalizing ? "Building Disk Map…" : "Scanning \(model.scanProgress.displayRoot)…")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)

                HStack(spacing: 14) {
                    Text("\(DiskFormat.countString(model.scanProgress.items)) items")
                    Text("·")
                    Text(DiskFormat.humanBytes(model.scanProgress.bytes))
                    Text("·")
                    Text(DiskFormat.duration(model.scanProgress.seconds))
                }
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.65))

                if model.scanProgress.reusedFolders > 0 {
                    Text("\(DiskFormat.countString(UInt64(model.scanProgress.reusedFolders))) unchanged folders reused")
                        .font(.system(size: 11))
                        .foregroundStyle(.green.opacity(0.8))
                }
            }

            Button(role: .cancel) {
                model.cancelScan()
            } label: {
                Text("Cancel Scan")
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.bordered)
        }
        .padding(32)
    }

    private func emptyPlaceholderView() -> some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.pie")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.35))
            Text("No Scan Data Loaded")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.85))
            Button("Scan Now") {
                model.startScan(path: model.currentPath.isEmpty ? DiskAtlasConstants.dataRoot : model.currentPath, quick: false)
            }
            .buttonStyle(.borderedProminent)
        }
    }
}
