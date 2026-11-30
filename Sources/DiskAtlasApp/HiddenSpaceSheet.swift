import DiskAtlasCore
import SwiftUI

struct HiddenSpaceSheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Storage & Hidden Space Breakdown")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                    if let summary = model.activeSummary {
                        Text("\(summary.mount) · \(summary.device)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            Divider().overlay(.white.opacity(0.08))

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let summary = model.activeSummary {
                        overviewBar(summary: summary)
                        otherAPFSVolumesSection(summary: summary)
                        snapshotsSection(summary: summary)
                        restrictedAndFDASection(summary: summary)
                        purgeableSection(summary: summary)
                    } else {
                        Text("Volume summary unavailable.")
                            .foregroundStyle(.white.opacity(0.6))
                            .padding()
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 560, height: 650)
        .background(Color(red: 0.13, green: 0.138, blue: 0.155))
        .preferredColorScheme(.dark)
    }

    private func overviewBar(summary: VolumeSummary) -> some View {
        let total = max(1.0, Double(summary.total))
        let scanned = Double(summary.scanned ?? 0)
        let otherVols = Double(summary.otherVolumesBytes)
        let hidden = Double(summary.hidden ?? 0)
        let free = Double(summary.free)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Container Overview")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("\(DiskFormat.humanBytes(summary.used)) used of \(DiskFormat.humanBytes(summary.total))")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
            }

            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    if scanned > 0 {
                        Rectangle()
                            .fill(Color(red: 0.30, green: 0.80, blue: 0.50))
                            .frame(width: max(3, geo.size.width * (scanned / total)))
                    }
                    if otherVols > 0 {
                        Rectangle()
                            .fill(Color(red: 0.42, green: 0.44, blue: 0.72))
                            .frame(width: max(3, geo.size.width * (otherVols / total)))
                    }
                    if hidden > 0 {
                        Rectangle()
                            .fill(Color(red: 0.62, green: 0.36, blue: 0.68))
                            .frame(width: max(3, geo.size.width * (hidden / total)))
                    }
                    if free > 0 {
                        Rectangle()
                            .fill(.white.opacity(0.10))
                            .frame(maxWidth: .infinity)
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)

            HStack(spacing: 16) {
                if let sc = summary.scanned {
                    legendDot("Scanned files", DiskFormat.humanBytes(sc), Color(red: 0.30, green: 0.80, blue: 0.50))
                }
                legendDot("Other APFS", DiskFormat.humanBytes(summary.otherVolumesBytes), Color(red: 0.42, green: 0.44, blue: 0.72))
                if let h = summary.hidden {
                    legendDot("Hidden", DiskFormat.humanBytes(h), Color(red: 0.62, green: 0.36, blue: 0.68))
                }
                legendDot("Free", DiskFormat.humanBytes(summary.free), .white.opacity(0.35))
            }
        }
        .padding(14)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func legendDot(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.55))
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }

    private func otherAPFSVolumesSection(summary: VolumeSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Other APFS Volumes in Container")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text(DiskFormat.humanBytes(summary.otherVolumesBytes))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
            }

            if summary.otherVolumes.isEmpty {
                Text("No sibling APFS volumes detected.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
            } else {
                VStack(spacing: 4) {
                    ForEach(summary.otherVolumes) { vol in
                        HStack {
                            Text(vol.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.88))
                            if !vol.roles.isEmpty {
                                Text(vol.roles.joined(separator: ", "))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(.white.opacity(0.06), in: Capsule())
                            }
                            Spacer()
                            Text(DiskFormat.humanBytes(vol.size))
                                .font(.system(size: 12.5))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(12)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func snapshotsSection(summary: VolumeSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Local APFS Snapshots")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("\(summary.snapshots.count) found")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            }

            if summary.snapshots.isEmpty {
                Text("No local Time Machine snapshots on this volume.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    ForEach(summary.snapshots, id: \.self) { snap in
                        let datePart = extractSnapshotDate(snap)
                        let deleteCmd = "sudo tmutil deletelocalsnapshots \(datePart)"
                        HStack(spacing: 8) {
                            Text(snap)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                model.copyToClipboard(deleteCmd, toast: "Copied tmutil delete command")
                            } label: {
                                Label("Copy Delete Cmd", systemImage: "doc.on.doc")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(12)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func restrictedAndFDASection(summary: VolumeSummary) -> some View {
        let adminCmd = "sudo env HOME=\"$HOME\" diskatlas scan / && sudo chown -R \"$USER\" ~/.cache/diskatlas"
        let restricted = summary.restrictedFolders ?? 0

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Restricted Folders & Permissions")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("\(restricted) unreadable")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(restricted > 0 ? .orange : .green)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Protected folders (Mail, Safari, system containers, and other users' home directories) cannot be scanned without Full Disk Access or administrator privileges. Their bytes appear in hidden space.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))

                HStack(spacing: 10) {
                    Button {
                        model.openFullDiskAccessSettings()
                    } label: {
                        Label("Full Disk Access Settings", systemImage: "lock.shield")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        model.copyToClipboard(adminCmd, toast: "Copied Admin Scan command")
                    } label: {
                        Label("Copy Admin Scan Command", systemImage: "terminal")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func purgeableSection(summary: VolumeSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Purgeable Space")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

            HStack {
                Text("macOS reports \(DiskFormat.humanBytes(summary.purgeable)) of purgeable caches/snapshots it can automatically reclaim when space is needed, bringing effective availability from \(DiskFormat.humanBytes(summary.free)) to \(DiskFormat.humanBytes(summary.freePlusPurgeable)).")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(12)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func extractSnapshotDate(_ snap: String) -> String {
        // Format: com.apple.TimeMachine.2026-11-30-105200.local
        let parts = snap.split(separator: ".")
        for part in parts {
            if part.count >= 16 && part.contains("-") && part.first?.isNumber == true {
                return String(part)
            }
        }
        return snap
    }
}
