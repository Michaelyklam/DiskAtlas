import DiskAtlasCore
import SwiftUI
import UniformTypeIdentifiers

struct VolumesHomeView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false

    private let pageBackground = Color(red: 0.133, green: 0.141, blue: 0.160)
    private let cardBackground = Color(red: 0.172, green: 0.181, blue: 0.204)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                headerSection()

                volumesSection()

                if !model.customFolders.isEmpty {
                    recentFoldersSection()
                }

                if !model.hasFullDiskAccess {
                    fdaBanner()
                }

                dropHintFooter()
            }
            .padding(28)
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
        }
        .background(pageBackground)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(14)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 32))
                            Text("Drop Folder to Map with DiskAtlas")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    // MARK: - Header

    private func headerSection() -> some View {
        HStack(spacing: 14) {
            SunburstMiniLogo()
                .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text("DiskAtlas")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Select a disk or drop any folder to visualize storage usage")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()

            HStack(spacing: 10) {
                Button {
                    model.refreshVolumes()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 30, height: 28)
                }
                .buttonStyle(.bordered)
                .help("Refresh Disks")

                Button {
                    model.chooseFolderToScan()
                } label: {
                    Label("Scan Folder…", systemImage: "folder.badge.plus")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Volumes List

    private func volumesSection() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("DISKS & VOLUMES")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.45))

            VStack(spacing: 12) {
                ForEach(model.volumes) { vol in
                    volumeCard(vol)
                }
            }
        }
    }

    private func volumeCard(_ vol: VolumeInfo) -> some View {
        let gaugeColor = AtlasColor.usageGauge(fraction: vol.usedFraction).swiftUIColor
        let hasCache = vol.scannedAt != nil

        return HStack(spacing: 18) {
            // Continuous-hue ring gauge
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.09), lineWidth: 6.5)
                Circle()
                    .trim(from: 0, to: vol.usedFraction)
                    .stroke(gaugeColor, style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int(round(vol.usedFraction * 100)))%")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("used")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.48))
                }
            }
            .frame(width: 56, height: 56)

            // Drive metadata
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: vol.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(vol.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)

                    if let scannedAt = vol.scannedAt {
                        Text("Scanned \(DiskFormat.relativeAge(from: scannedAt))")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.green.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.green.opacity(0.14), in: Capsule())
                    }
                }

                HStack(spacing: 12) {
                    Text("\(DiskFormat.humanBytes(vol.usedBytes)) used of \(DiskFormat.humanBytes(vol.totalBytes))")
                    Text("·")
                    Text("\(DiskFormat.humanBytes(vol.freeBytes)) free")
                    if vol.purgeableBytes > 100_000_000 {
                        Text("(\(DiskFormat.humanBytes(vol.freePlusPurgeableBytes)) w/ purgeable)")
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.65))
            }

            Spacer(minLength: 10)

            // Actions
            HStack(spacing: 8) {
                if vol.isEjectable {
                    Button {
                        model.ejectVolume(vol)
                    } label: {
                        Image(systemName: "eject.fill")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .help("Eject \(vol.name)")
                }

                if hasCache {
                    Button {
                        model.activeVolume = vol
                        model.screen = .map
                        model.startScan(path: vol.scanPath, quick: true)
                    } label: {
                        Label("Quick Scan", systemImage: "bolt.fill")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isScanning)
                    .help("Rescan only folders whose modification time changed")

                    Button {
                        model.openVolume(vol)
                    } label: {
                        Text("Open Map")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        model.openVolume(vol)
                    } label: {
                        Label("Scan Disk", systemImage: "waveform.path.ecg")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isScanning)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - Recently Scanned Custom Folders

    private func recentFoldersSection() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SCANNED FOLDERS")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.45))

            VStack(spacing: 8) {
                ForEach(model.customFolders) { folder in
                    HStack(spacing: 12) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.blue.opacity(0.85))

                        VStack(alignment: .leading, spacing: 2) {
                            Text((folder.displayPath as NSString).lastPathComponent)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(folder.displayPath)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.48))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(DiskFormat.humanBytes(folder.size))
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.9))
                            Text(DiskFormat.relativeAge(from: folder.scannedAt))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.45))
                        }

                        Button("Open") {
                            model.openCachedFolder(root: folder.root)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.white.opacity(0.06), lineWidth: 1)
                    )
                }
            }
        }
    }

    // MARK: - Full Disk Access Helper

    private func fdaBanner() -> some View {
        let adminCmd = "sudo env HOME=\"$HOME\" diskatlas scan / && sudo chown -R \"$USER\" ~/.cache/diskatlas"
        return HStack(spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20))
                .foregroundStyle(.orange.opacity(0.9))

            VStack(alignment: .leading, spacing: 3) {
                Text("Full Disk Access Not Enabled")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Without Full Disk Access, protected folders (Mail, Safari, system containers) show up as hidden space.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
            }

            Spacer()

            Button("Open Settings") {
                model.openFullDiskAccessSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Copy Admin Scan") {
                model.copyToClipboard(adminCmd, toast: "Copied Admin Scan CLI command")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.orange.opacity(0.28), lineWidth: 1)
        )
    }

    private func dropHintFooter() -> some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.point.up.left")
                .font(.system(size: 12))
            Text("Tip: Drag and drop any folder from Finder onto this window to scan it immediately. Cloud-only iCloud/Dropbox files are never downloaded.")
                .font(.system(size: 11.5))
        }
        .foregroundStyle(.white.opacity(0.42))
        .padding(.top, 4)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) else {
            return false
        }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                return
            }
            Task { @MainActor in
                model.openOrScanFolder(url: url)
            }
        }
        return true
    }
}

/// Crisp simplified sunburst mark for the DiskAtlas header (matches AppIcon.icns: rounded borderless sectors, max 2 splits).
struct SunburstMiniLogo: View {
    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let scale = min(size.width, size.height) / 760.0
            let r0 = 104.0 * scale
            let r1 = 224.0 * scale
            let r2 = 244.0 * scale
            let r3 = 364.0 * scale
            let halfGap = 10.0 * scale
            let cr = 24.0 * scale

            func roundedSector(rInner: Double, rOuter: Double, a0Deg: Double, a1Deg: Double) -> Path {
                // Convert y-up icon degrees to SwiftUI y-down by mirroring vertically (negate y after computing y-up).
                let a0 = a0Deg * .pi / 180.0
                let a1 = a1Deg * .pi / 180.0
                let cRad = min(cr, (rOuter - rInner) * 0.45)
                let rOC = rOuter - cRad
                let rIC = rInner + cRad
                let dOut = asin(min(0.99, (halfGap + cRad) / rOC))
                let dIn = asin(min(0.99, (halfGap + cRad) / rIC))

                let tOS = a0 + dOut
                let tOE = a1 - dOut
                let tIE = a1 - dIn
                let tIS = a0 + dIn

                func pt(_ r: Double, _ ang: Double) -> CGPoint {
                    CGPoint(x: c.x + r * cos(ang), y: c.y - r * sin(ang))
                }

                let cOS = pt(rOC, tOS)
                let cOE = pt(rOC, tOE)
                let cIE = pt(rIC, tIE)
                let cIS = pt(rIC, tIS)

                var p = Path()
                // In y-down coordinates, negated angles reverse clockwise flag relative to y-up.
                p.addArc(center: cOS, radius: cRad, startAngle: .radians(-(a0 - .pi / 2)), endAngle: .radians(-tOS), clockwise: true)
                if tOE > tOS {
                    p.addArc(center: c, radius: rOuter, startAngle: .radians(-tOS), endAngle: .radians(-tOE), clockwise: true)
                }
                p.addArc(center: cOE, radius: cRad, startAngle: .radians(-tOE), endAngle: .radians(-(a1 + .pi / 2)), clockwise: true)
                p.addArc(center: cIE, radius: cRad, startAngle: .radians(-(a1 + .pi / 2)), endAngle: .radians(-(tIE + .pi)), clockwise: true)
                if tIE > tIS {
                    p.addArc(center: c, radius: rInner, startAngle: .radians(-tIE), endAngle: .radians(-tIS), clockwise: false)
                }
                p.addArc(center: cIS, radius: cRad, startAngle: .radians(-(tIS + .pi)), endAngle: .radians(-(a0 - .pi / 2)), clockwise: true)
                p.closeSubpath()
                return p
            }

            let slices: [(Double, Double, Double, Double, Color)] = [
                (105, 295, r0, r1, AtlasColor.hsv(h: 0.37, s: 0.78, v: 0.94).swiftUIColor),
                (35, 105, r0, r1, AtlasColor.hsv(h: 0.75, s: 0.74, v: 0.96).swiftUIColor),
                (-28, 35, r0, r1, AtlasColor.hsv(h: 0.91, s: 0.74, v: 0.98).swiftUIColor),
                (105, 196, r2, r3, AtlasColor.hsv(h: 0.54, s: 0.66, v: 0.98).swiftUIColor),
                (196, 282, r2, r3, AtlasColor.hsv(h: 0.11, s: 0.68, v: 0.99).swiftUIColor),
                (35, 69, r2, r3, AtlasColor.hsv(h: 0.80, s: 0.58, v: 1.0).swiftUIColor),
                (69, 98, r2, r3, AtlasColor.hsv(h: 0.70, s: 0.58, v: 1.0).swiftUIColor),
                (-28, 22, r2, r3, AtlasColor.hsv(h: 0.94, s: 0.58, v: 1.0).swiftUIColor),
            ]

            for (a0, a1, ri, ro, color) in slices {
                let p = roundedSector(rInner: ri, rOuter: ro, a0Deg: a0, a1Deg: a1)
                context.fill(p, with: .color(color))
            }
        }
    }
}
