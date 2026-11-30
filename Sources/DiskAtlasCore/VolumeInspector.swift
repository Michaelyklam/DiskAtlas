import Darwin
import Foundation

public enum VolumeInspector {
    private static let knownFirmlinkPrefixes = [
        "/Users",
        "/Applications",
        "/Library",
        "/private",
        "/opt",
        "/usr/local",
        "/cores",
    ]

    // MARK: - Path Resolution & Display

    public static func resolvePath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = ((trimmed.isEmpty ? DiskAtlasConstants.dataRoot : trimmed) as NSString).expandingTildeInPath
        var path = DiskCache.normalizePath(expanded)

        let dataRoot = DiskAtlasConstants.dataRoot
        let hasDataRoot = FileManager.default.fileExists(atPath: dataRoot)

        if path == "/" {
            return hasDataRoot ? dataRoot : "/"
        }
        if path == dataRoot || path.hasPrefix(dataRoot + "/") {
            return path
        }

        // Resolve leading symlinks (e.g. /var -> /private/var, /tmp -> /private/tmp) if path exists.
        if FileManager.default.fileExists(atPath: path) {
            let resolved = DiskCache.normalizePath(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
            if resolved == dataRoot || resolved.hasPrefix(dataRoot + "/") {
                return resolved
            }
            path = resolved
        }

        // Verify macOS firmlink equivalence by matching (st_dev, st_ino) against /System/Volumes/Data.
        if hasDataRoot {
            let candidate = dataRoot + (path.hasPrefix("/") ? path : "/" + path)
            var stOrig = stat()
            var stData = stat()
            if stat(path, &stOrig) == 0 && stat(candidate, &stData) == 0 {
                if stOrig.st_dev == stData.st_dev && stOrig.st_ino == stData.st_ino {
                    return candidate
                }
            } else {
                // Fallback for non-existent paths (e.g. deleted path queried inside an existing cache).
                for prefix in knownFirmlinkPrefixes {
                    if path == prefix || path.hasPrefix(prefix + "/") {
                        return candidate
                    }
                }
            }
        }

        return path
    }

    public static func displayPath(_ resolvedPath: String) -> String {
        let normalized = DiskCache.normalizePath(resolvedPath)
        let dataRoot = DiskAtlasConstants.dataRoot
        if normalized == dataRoot {
            return "/"
        }
        let prefix = dataRoot + "/"
        if normalized.hasPrefix(prefix) {
            return String(normalized.dropFirst(dataRoot.count))
        }
        return normalized
    }

    // MARK: - Full Disk Access Probe

    /// Non-invasive read-only probe checking whether the current process can open TCC-protected directories.
    public static func hasFullDiskAccess() -> Bool {
        let tccDir = "/Library/Application Support/com.apple.TCC"
        if let dir = opendir(tccDir) {
            closedir(dir)
            return true
        }

        let home = NSHomeDirectory()
        let probes = [
            home + "/Library/Safari",
            home + "/Library/Mail",
            home + "/Library/Messages",
        ]
        var sawReadable = false
        for probe in probes {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: probe, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if let dir = opendir(probe) {
                closedir(dir)
                sawReadable = true
            } else if errno == EPERM || errno == EACCES {
                return false
            }
        }
        return sawReadable
    }

    // MARK: - Mounted Volumes & Cached Folders

    public static func mountedVolumes(cacheDir: String = DiskAtlasConstants.cacheDir) -> [VolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsBrowsableKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        let hasDataRoot = FileManager.default.fileExists(atPath: DiskAtlasConstants.dataRoot)
        var seenScanPaths: Set<String> = []
        var volumes: [VolumeInfo] = []

        for url in urls {
            let mountPath = DiskCache.normalizePath(url.path)
            if mountPath.hasPrefix("/System/Volumes/") {
                continue
            }

            let rv = try? url.resourceValues(forKeys: Set(keys))
            if rv?.volumeIsBrowsable == false && mountPath != "/" {
                continue
            }

            let scanPath = (mountPath == "/" && hasDataRoot) ? DiskAtlasConstants.dataRoot : mountPath
            if !seenScanPaths.insert(scanPath).inserted {
                continue
            }

            var st = statfs()
            let hasStatFS = (statfs(scanPath, &st) == 0) || (statfs(mountPath, &st) == 0)

            let totalBytes: UInt64
            let freeBytes: UInt64
            if hasStatFS {
                let bsize = UInt64(st.f_bsize)
                totalBytes = UInt64(st.f_blocks) &* bsize
                freeBytes = UInt64(st.f_bavail) &* bsize
            } else {
                totalBytes = UInt64(max(0, rv?.volumeTotalCapacity ?? 0))
                freeBytes = UInt64(max(0, rv?.volumeAvailableCapacity ?? 0))
            }

            guard totalBytes > 0 else { continue }

            let importantAvail = UInt64(max(0, rv?.volumeAvailableCapacityForImportantUsage ?? 0))
            let effectiveAvail = max(freeBytes, min(totalBytes, importantAvail))
            let purgeableBytes = effectiveAvail >= freeBytes ? effectiveAvail - freeBytes : 0

            let name = rv?.volumeName ?? (mountPath == "/" ? "Macintosh HD" : (mountPath as NSString).lastPathComponent)
            let isEjectable = rv?.volumeIsEjectable ?? false
            let isInternal = rv?.volumeIsInternal ?? (mountPath == "/")
            let isLocal = rv?.volumeIsLocal ?? true
            let scannedAt = DiskCache(root: scanPath, cacheDir: cacheDir)?.header.scannedAt

            volumes.append(VolumeInfo(
                name: name,
                mountPath: mountPath,
                scanPath: scanPath,
                displayPath: displayPath(scanPath),
                totalBytes: totalBytes,
                freeBytes: freeBytes,
                purgeableBytes: purgeableBytes,
                isEjectable: isEjectable,
                isInternal: isInternal,
                isLocal: isLocal,
                scannedAt: scannedAt
            ))
        }

        volumes.sort { lhs, rhs in
            if lhs.mountPath == "/" { return true }
            if rhs.mountPath == "/" { return false }
            if lhs.isInternal != rhs.isInternal { return lhs.isInternal }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return volumes
    }

    public static func cachedCustomFolders(cacheDir: String = DiskAtlasConstants.cacheDir) -> [CachedFolderInfo] {
        let mountedRoots = Set(mountedVolumes(cacheDir: cacheDir).map(\.scanPath))
        var folders: [CachedFolderInfo] = []

        for root in DiskCache.knownRoots(cacheDir: cacheDir) {
            if mountedRoots.contains(root) { continue }
            guard let cache = DiskCache(root: root, cacheDir: cacheDir) else { continue }
            folders.append(CachedFolderInfo(
                root: cache.root,
                displayPath: displayPath(cache.root),
                size: cache.size(0),
                scannedAt: cache.header.scannedAt
            ))
        }

        folders.sort { $0.scannedAt > $1.scannedAt }
        return folders
    }

    // MARK: - Detailed Volume & APFS Summary

    public static func summary(for rawPath: String, cacheDir: String = DiskAtlasConstants.cacheDir) -> VolumeSummary? {
        let resolved = resolvePath(rawPath)
        var st = statfs()
        let ok = statfs(resolved, &st) == 0 || statfs(rawPath, &st) == 0
        guard ok else { return nil }

        let blockSize = UInt64(st.f_bsize)
        let total = UInt64(st.f_blocks) &* blockSize
        let free = UInt64(st.f_bavail) &* blockSize
        let used = total >= free ? total - free : 0
        let mount = fixedCString(from: st.f_mntonname)
        let device = fixedCString(from: st.f_mntfromname)

        let mountURL = URL(fileURLWithPath: mount)
        let rv = try? mountURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let importantAvail = UInt64(max(0, rv?.volumeAvailableCapacityForImportantUsage ?? 0))
        let freePlusPurgeable = max(free, min(total, importantAvail))
        let purgeable = freePlusPurgeable >= free ? freePlusPurgeable - free : 0

        let apfsInfo = inspectAPFSContainer(forDevice: device, mountPoint: mount)
        let otherVolumes = apfsInfo.otherVolumes
        let otherVolumesBytes = otherVolumes.reduce(UInt64(0)) { $0 &+ $1.size }
        let volumeUsed = apfsInfo.currentVolumeUsed ?? (used >= otherVolumesBytes ? used - otherVolumesBytes : used)

        let tmMount = displayPath(mount)
        let snapshots = listLocalSnapshots(forMount: tmMount)

        let coveringCache = DiskCache.cache(covering: resolved, cacheDir: cacheDir)
        var scanned: UInt64?
        var scanRoot: String?
        var hidden: UInt64?
        var restrictedFolders: Int?
        var scannedAt: String?

        if let cache = coveringCache {
            let scannedBytes: UInt64
            if let idx = cache.find(resolved) {
                scannedBytes = cache.size(idx)
            } else {
                scannedBytes = cache.size(0)
            }
            scanned = scannedBytes
            scanRoot = displayPath(cache.root)
            restrictedFolders = cache.header.restricted
            scannedAt = cache.header.scannedAt

            // Compute hidden space when the covering cache covers the whole volume root.
            let isWholeVolumeCache = (cache.root == mount) || (displayPath(cache.root) == displayPath(mount))
            if isWholeVolumeCache {
                let accounted = cache.size(0) &+ otherVolumesBytes
                hidden = used > accounted ? used - accounted : 0
            }
        }

        return VolumeSummary(
            path: displayPath(resolved),
            mount: mount,
            device: device,
            total: total,
            used: used,
            free: free,
            purgeable: purgeable,
            freePlusPurgeable: freePlusPurgeable,
            otherVolumes: otherVolumes,
            otherVolumesBytes: otherVolumesBytes,
            volumeUsed: volumeUsed,
            snapshots: snapshots,
            scanned: scanned,
            scanRoot: scanRoot,
            hidden: hidden,
            restrictedFolders: restrictedFolders,
            scannedAt: scannedAt
        )
    }

    // MARK: - Private Helpers

    private static func fixedCString<T>(from tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let len = bytes.firstIndex(of: 0) ?? bytes.count
            return String(decoding: bytes.prefix(len), as: UTF8.self)
        }
    }

    private static func runSubprocess(_ executablePath: String, arguments: [String]) -> Data? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return data
    }

    private static func inspectAPFSContainer(
        forDevice rawDevice: String,
        mountPoint: String
    ) -> (otherVolumes: [APFSVolumeEntry], currentVolumeUsed: UInt64?) {
        guard let plistData = runSubprocess("/usr/sbin/diskutil", arguments: ["apfs", "list", "-plist"]),
              let rootObj = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let containers = rootObj["Containers"] as? [[String: Any]] else {
            return ([], nil)
        }

        let devId = rawDevice.hasPrefix("/dev/") ? String(rawDevice.dropFirst(5)) : rawDevice

        for container in containers {
            guard let volumes = container["Volumes"] as? [[String: Any]] else { continue }

            var matchedCurrent = false
            var currentUsed: UInt64?
            var siblings: [APFSVolumeEntry] = []

            for vol in volumes {
                let volDev = vol["DeviceIdentifier"] as? String ?? ""
                let volMount = vol["MountPoint"] as? String ?? ""
                let volName = (vol["Name"] as? String) ?? volDev
                let roles = (vol["Roles"] as? [String])?.filter { !$0.isEmpty && $0 != "None" } ?? []
                let capNum = vol["CapacityInUse"] as? NSNumber
                let capBytes = capNum?.uint64Value ?? 0

                let isCurrent = (!volDev.isEmpty && (volDev == devId || devId.hasPrefix(volDev + "s")))
                    || (!volMount.isEmpty && volMount == mountPoint)

                if isCurrent {
                    matchedCurrent = true
                    currentUsed = capBytes
                } else {
                    siblings.append(APFSVolumeEntry(
                        name: volName.isEmpty ? volDev : volName,
                        roles: roles,
                        device: volDev,
                        size: capBytes
                    ))
                }
            }

            if matchedCurrent {
                siblings.sort { lhs, rhs in
                    if lhs.size != rhs.size { return lhs.size > rhs.size }
                    return lhs.name < rhs.name
                }
                return (siblings, currentUsed)
            }
        }

        return ([], nil)
    }

    private static func listLocalSnapshots(forMount mount: String) -> [String] {
        guard let data = runSubprocess("/usr/bin/tmutil", arguments: ["listlocalsnapshots", mount]),
              let text = String(data: data, encoding: .utf8) else {
            return []
        }

        var out: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("com.apple.") {
                out.append(line)
            }
        }
        return out
    }
}
