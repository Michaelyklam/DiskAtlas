import Darwin
import Foundation

/// Zero-copy memory-mapped binary snapshot store ("DAS1" format).
///
/// Binary layout (little-endian):
///   [0..<4]                   magic: UInt32 (0x4441_5331 == "DAS1")
///   [4..<8]                   jsonHeaderLength: UInt32
///   [8..<(8+jsonHeaderLen)]   UTF-8 JSON CacheHeader
///   [pad to 8-byte boundary]  0..7 zero bytes -> tableOffset
///   [tableOffset..+48]        BinaryTableHeader (6 x UInt64):
///                               nodeCount, nameTableBytes, nodesOffset,
///                               namesOffset, totalFileBytes, reservedFlags
///   [nodesOffset..]           nodeCount x 48-byte aligned NodeRecord (BFS order,
///                             children stored contiguously & sorted descending by size)
///   [namesOffset..]           UTF-8 concatenated name pool
public final class DiskCache: @unchecked Sendable {
    private static let tableHeaderSize = 48
    private static let nodeRecordSize = 48

    private let data: Data
    public let root: String
    public let header: CacheHeader
    public let nodeCount: Int
    public let cacheDir: String

    private let nodesOffset: Int
    private let namesOffset: Int
    private let nameTableBytes: Int

    // MARK: - Path & Discovery Helpers

    internal static func normalizePath(_ raw: String) -> String {
        if raw.isEmpty { return "/" }
        var p = (raw as NSString).standardizingPath
        while p.count > 1 && p.hasSuffix("/") {
            p.removeLast()
        }
        return p.isEmpty ? "/" : p
    }

    private static func cacheKey(for root: String) -> String {
        let normalized = normalizePath(root)
        let bytes = Array(normalized.utf8)

        // Dual 64-bit FNV-1a with distinct seeds produces a deterministic 128-bit hex key.
        var h1: UInt64 = 0xcbf2_9ce4_8422_2325
        var h2: UInt64 = 0x8422_2325_cbf2_9ce4
        let prime: UInt64 = 0x0000_0100_0000_01b3
        for b in bytes {
            h1 ^= UInt64(b)
            h1 = h1 &* prime
            h2 ^= UInt64(b ^ 0x5A)
            h2 = h2 &* prime
        }
        return String(format: "%016llx%016llx", h1, h2)
    }

    public static func cachePath(for root: String, cacheDir: String = DiskAtlasConstants.cacheDir) -> String {
        let dir = normalizePath(cacheDir)
        return dir + "/" + cacheKey(for: root) + ".das1"
    }

    public static func progressPath(for root: String, cacheDir: String = DiskAtlasConstants.cacheDir) -> String {
        let dir = normalizePath(cacheDir)
        return dir + "/" + cacheKey(for: root) + ".progress.json"
    }

    public static func knownRoots(cacheDir: String = DiskAtlasConstants.cacheDir) -> [String] {
        let dir = normalizePath(cacheDir)
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            return []
        }
        var roots: Set<String> = []
        for file in entries where file.hasSuffix(".das1") {
            let full = dir + "/" + file
            if let cache = DiskCache(filePath: full, cacheDir: dir) {
                roots.insert(cache.root)
            }
        }
        return roots.sorted()
    }

    public static func cache(covering rawPath: String, cacheDir: String = DiskAtlasConstants.cacheDir) -> DiskCache? {
        let dir = normalizePath(cacheDir)
        let target = normalizePath(rawPath)
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            return nil
        }

        var best: DiskCache?
        for file in entries where file.hasSuffix(".das1") {
            let full = dir + "/" + file
            guard let candidate = DiskCache(filePath: full, cacheDir: dir) else { continue }
            let covers: Bool
            if target == candidate.root {
                covers = true
            } else if candidate.root == "/" {
                covers = target.hasPrefix("/")
            } else {
                covers = target.hasPrefix(candidate.root + "/")
            }
            guard covers else { continue }

            if let current = best {
                if candidate.root.count > current.root.count {
                    best = candidate
                } else if candidate.root.count == current.root.count,
                          candidate.header.scannedAt > current.header.scannedAt {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best
    }

    // MARK: - Zero-Copy Loading

    public convenience init?(root: String, cacheDir: String = DiskAtlasConstants.cacheDir) {
        let filePath = DiskCache.cachePath(for: root, cacheDir: cacheDir)
        self.init(filePath: filePath, cacheDir: cacheDir)
    }

    public init?(filePath: String, cacheDir: String? = nil) {
        let url = URL(fileURLWithPath: filePath)
        guard let mapped = try? Data(contentsOf: url, options: .alwaysMapped) else {
            return nil
        }
        let totalLen = mapped.count
        guard totalLen >= 8 else { return nil }

        let magic = Self.readUInt32(mapped, at: 0)
        guard magic == DiskAtlasConstants.cacheMagic else { return nil }

        let jsonLenU32 = Self.readUInt32(mapped, at: 4)
        let jsonLen = Int(jsonLenU32)
        guard jsonLen > 0, jsonLen <= totalLen - 8 else { return nil }

        let headerSlice = mapped.subdata(in: 8..<(8 + jsonLen))
        guard let decodedHeader = try? JSONDecoder().decode(CacheHeader.self, from: headerSlice) else {
            return nil
        }

        let unalignedTableOffset = 8 + jsonLen
        let tableOffset = (unalignedTableOffset + 7) & ~7
        guard tableOffset <= totalLen - Self.tableHeaderSize else { return nil }

        let nodeCountU64 = Self.readUInt64(mapped, at: tableOffset)
        let nameBytesU64 = Self.readUInt64(mapped, at: tableOffset + 8)
        let nodesOffU64  = Self.readUInt64(mapped, at: tableOffset + 16)
        let namesOffU64  = Self.readUInt64(mapped, at: tableOffset + 24)
        let expectedLen  = Self.readUInt64(mapped, at: tableOffset + 32)

        guard expectedLen == UInt64(totalLen) else { return nil }
        guard nodeCountU64 > 0, nodeCountU64 == UInt64(decodedHeader.nodeCount) else { return nil }
        guard nodeCountU64 <= UInt64(Int.max / Self.nodeRecordSize) else { return nil }
        guard nodesOffU64 >= UInt64(tableOffset + Self.tableHeaderSize) else { return nil }

        let (nodesByteLen, mulOverflow) = nodeCountU64.multipliedReportingOverflow(by: UInt64(Self.nodeRecordSize))
        guard !mulOverflow else { return nil }
        let (nodesEnd, addOverflow1) = nodesOffU64.addingReportingOverflow(nodesByteLen)
        guard !addOverflow1, nodesEnd <= namesOffU64 else { return nil }

        let (namesEnd, addOverflow2) = namesOffU64.addingReportingOverflow(nameBytesU64)
        guard !addOverflow2, namesEnd <= UInt64(totalLen) else { return nil }

        guard let nCount = Int(exactly: nodeCountU64),
              let nOffset = Int(exactly: nodesOffU64),
              let strOffset = Int(exactly: namesOffU64),
              let strBytes = Int(exactly: nameBytesU64) else {
            return nil
        }

        self.data = mapped
        self.header = decodedHeader
        self.root = Self.normalizePath(decodedHeader.root)
        self.nodeCount = nCount
        self.nodesOffset = nOffset
        self.namesOffset = strOffset
        self.nameTableBytes = strBytes
        self.cacheDir = Self.normalizePath(cacheDir ?? (filePath as NSString).deletingLastPathComponent)
    }

    // MARK: - Low-Level Unaligned Reads

    private static func readUInt8(_ data: Data, at offset: Int) -> UInt8 {
        data.withUnsafeBytes { buf in
            buf.loadUnaligned(fromByteOffset: offset, as: UInt8.self)
        }
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        data.withUnsafeBytes { buf in
            UInt16(littleEndian: buf.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        }
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { buf in
            UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        }
    }

    private static func readInt32(_ data: Data, at offset: Int) -> Int32 {
        data.withUnsafeBytes { buf in
            Int32(littleEndian: buf.loadUnaligned(fromByteOffset: offset, as: Int32.self))
        }
    }

    private static func readUInt64(_ data: Data, at offset: Int) -> UInt64 {
        data.withUnsafeBytes { buf in
            UInt64(littleEndian: buf.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
        }
    }

    private static func readInt64(_ data: Data, at offset: Int) -> Int64 {
        data.withUnsafeBytes { buf in
            Int64(littleEndian: buf.loadUnaligned(fromByteOffset: offset, as: Int64.self))
        }
    }

    private func recordOffset(_ idx: Int) -> Int? {
        guard idx >= 0 && idx < nodeCount else { return nil }
        return nodesOffset + idx * Self.nodeRecordSize
    }

    // MARK: - Node Accessors

    public func size(_ idx: Int) -> UInt64 {
        guard let off = recordOffset(idx) else { return 0 }
        return Self.readUInt64(data, at: off)
    }

    public func mtime(_ idx: Int) -> Int64 {
        guard let off = recordOffset(idx) else { return 0 }
        return Self.readInt64(data, at: off + 8)
    }

    public func count(_ idx: Int) -> UInt64 {
        guard let off = recordOffset(idx) else { return 0 }
        return Self.readUInt64(data, at: off + 16)
    }

    public func parent(_ idx: Int) -> Int {
        guard let off = recordOffset(idx) else { return -1 }
        let p = Int(Self.readInt32(data, at: off + 24))
        return (p >= 0 && p < nodeCount) ? p : -1
    }

    public func children(_ idx: Int) -> Range<Int> {
        guard let off = recordOffset(idx) else { return 0..<0 }
        let first = Int(Self.readUInt32(data, at: off + 28))
        let cnt = Int(Self.readUInt32(data, at: off + 32))
        guard cnt > 0, first >= 0, first <= nodeCount, cnt <= nodeCount - first else {
            return 0..<0
        }
        return first..<(first + cnt)
    }

    public func flags(_ idx: Int) -> NodeFlags {
        guard let off = recordOffset(idx) else { return [] }
        return NodeFlags(rawValue: Self.readUInt8(data, at: off + 42))
    }

    public func name(_ idx: Int) -> String {
        guard let off = recordOffset(idx) else { return "" }
        let nOff = Int(Self.readUInt32(data, at: off + 36))
        let nLen = Int(Self.readUInt16(data, at: off + 40))
        guard nLen > 0, nOff >= 0, nOff <= nameTableBytes, nLen <= nameTableBytes - nOff else {
            return ""
        }
        let absStart = namesOffset + nOff
        return data.withUnsafeBytes { buf in
            guard let rawBase = buf.baseAddress else { return "" }
            let base = rawBase.advanced(by: absStart).assumingMemoryBound(to: UInt8.self)
            return String(decoding: UnsafeBufferPointer(start: base, count: nLen), as: UTF8.self)
        }
    }

    public func path(_ idx: Int) -> String {
        guard idx >= 0 && idx < nodeCount else { return root }
        if idx == 0 { return root }

        var parts: [String] = []
        var cur = idx
        var guardSteps = 0
        while cur > 0 && guardSteps < 4096 {
            parts.append(name(cur))
            let p = parent(cur)
            if p < 0 { break }
            cur = p
            guardSteps += 1
        }
        parts.reverse()
        if root == "/" {
            return "/" + parts.joined(separator: "/")
        }
        return root + "/" + parts.joined(separator: "/")
    }

    public func find(_ rawTarget: String) -> Int? {
        let target = Self.normalizePath(rawTarget)
        if target == root { return 0 }

        let relative: Substring
        if root == "/" {
            guard target.hasPrefix("/") else { return nil }
            relative = target.dropFirst()
        } else {
            let prefix = root + "/"
            guard target.hasPrefix(prefix) else { return nil }
            relative = target.dropFirst(prefix.count)
        }

        var current = 0
        for component in relative.split(separator: "/") {
            let targetName = String(component)
            var matched: Int?
            for childIdx in children(current) {
                if flags(childIdx).contains(.small) { continue }
                if name(childIdx) == targetName {
                    matched = childIdx
                    break
                }
            }
            guard let next = matched else { return nil }
            current = next
        }
        return current
    }

    // MARK: - Scan & Subtree Rescan

    public static func performScan(
        root rawRoot: String,
        quick: Bool = false,
        threads: Int = max(4, ProcessInfo.processInfo.activeProcessorCount),
        cacheDir: String = DiskAtlasConstants.cacheDir,
        scannerRef: ((DiskScanner) -> Void)? = nil,
        progress: ((ScanProgress) -> Void)? = nil
    ) throws -> DiskCache {
        let normalizedRoot = normalizePath(rawRoot)
        let normalizedCacheDir = normalizePath(cacheDir)

        let previous: DiskCache? = quick ? DiskCache(root: normalizedRoot, cacheDir: normalizedCacheDir) : nil
        let scanner = DiskScanner()
        scannerRef?(scanner)

        let summary = try scanner.run(
            rootPath: normalizedRoot,
            threads: threads,
            keepFileBytes: DiskAtlasConstants.keepFileBytes,
            previousCache: previous,
            quick: quick,
            progress: progress
        )

        let header = CacheHeader(
            version: 1,
            root: normalizedRoot,
            scannedAt: DiskFormat.iso8601Now(),
            seconds: summary.elapsedSeconds,
            items: summary.totalItems,
            totalBytes: summary.root.size,
            nodeCount: summary.totalNodes,
            restricted: summary.restrictedFolders,
            quick: quick,
            keepFileBytes: DiskAtlasConstants.keepFileBytes
        )

        let targetPath = cachePath(for: normalizedRoot, cacheDir: normalizedCacheDir)
        try writeSnapshotAtomically(root: summary.root, header: header, to: targetPath, cacheDir: normalizedCacheDir)

        guard let loaded = DiskCache(filePath: targetPath, cacheDir: normalizedCacheDir) else {
            throw DiskCacheError.invalidCache("Failed to reload written snapshot at \(targetPath)")
        }
        return loaded
    }

    public func rescanSubtree(
        at rawPath: String,
        threads: Int = max(4, ProcessInfo.processInfo.activeProcessorCount),
        scannerRef: ((DiskScanner) -> Void)? = nil,
        progress: ((ScanProgress) -> Void)? = nil
    ) throws -> DiskCache {
        let normalizedInput = Self.normalizePath(rawPath)
        let targetIdx: Int
        if let idx = find(normalizedInput) {
            targetIdx = idx
        } else {
            let resolved = VolumeInspector.resolvePath(rawPath)
            guard let idx = find(resolved) else {
                throw DiskCacheError.pathNotFoundInCache(rawPath)
            }
            targetIdx = idx
        }

        if targetIdx == 0 {
            return try DiskCache.performScan(
                root: root,
                quick: false,
                threads: threads,
                cacheDir: cacheDir,
                scannerRef: scannerRef,
                progress: progress
            )
        }

        let targetPath = path(targetIdx)
        let startNanos = DispatchTime.now().uptimeNanoseconds

        let scanner = DiskScanner()
        scannerRef?(scanner)
        let subtreeSummary = try scanner.run(
            rootPath: targetPath,
            threads: threads,
            keepFileBytes: header.keepFileBytes,
            previousCache: nil,
            quick: false,
            progress: progress
        )

        // Preserve target node's name in the parent directory.
        let replacement = subtreeSummary.root
        replacement.name = name(targetIdx)

        // Reconstruct full in-memory tree iteratively, splicing replacement at targetIdx.
        let mergedRoot = cloneTreeSplicing(replaceIndex: targetIdx, with: replacement)
        let rolled = DiskScanner.rollUpAndCount(root: mergedRoot)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startNanos) / 1_000_000_000.0

        let updatedHeader = CacheHeader(
            version: 1,
            root: root,
            scannedAt: DiskFormat.iso8601Now(),
            seconds: elapsed,
            items: rolled.totalItems,
            totalBytes: mergedRoot.size,
            nodeCount: rolled.nodeCount,
            restricted: rolled.restrictedCount,
            quick: false,
            keepFileBytes: header.keepFileBytes
        )

        let destPath = Self.cachePath(for: root, cacheDir: cacheDir)
        try Self.writeSnapshotAtomically(root: mergedRoot, header: updatedHeader, to: destPath, cacheDir: cacheDir)

        guard let reloaded = DiskCache(filePath: destPath, cacheDir: cacheDir) else {
            throw DiskCacheError.invalidCache("Failed to reload spliced snapshot at \(destPath)")
        }
        return reloaded
    }

    private func cloneTreeSplicing(replaceIndex: Int, with replacement: ScanNode) -> ScanNode {
        let rootClone = ScanNode(
            name: name(0),
            flags: flags(0),
            mtime: mtime(0),
            size: size(0),
            count: count(0)
        )
        var stack: [(oldIdx: Int, newNode: ScanNode)] = [(0, rootClone)]

        while let (oldIdx, newNode) = stack.popLast() {
            let childRange = children(oldIdx)
            if childRange.isEmpty { continue }
            var newChildren: [ScanNode] = []
            newChildren.reserveCapacity(childRange.count)
            for cIdx in childRange {
                if cIdx == replaceIndex {
                    newChildren.append(replacement)
                } else {
                    let cloned = ScanNode(
                        name: name(cIdx),
                        flags: flags(cIdx),
                        mtime: mtime(cIdx),
                        size: size(cIdx),
                        count: count(cIdx)
                    )
                    newChildren.append(cloned)
                    if !children(cIdx).isEmpty {
                        stack.append((cIdx, cloned))
                    }
                }
            }
            newNode.children = newChildren
        }
        return rootClone
    }

    // MARK: - Atomic Binary Serializer

    private static func writeSnapshotAtomically(
        root: ScanNode,
        header: CacheHeader,
        to destPath: String,
        cacheDir: String
    ) throws {
        try FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)

        // Flatten tree in BFS order so each node's children are contiguous and pre-sorted.
        var bfsNodes: [ScanNode] = []
        var parentIndices: [Int32] = []
        var firstChildIndices: [UInt32] = []

        bfsNodes.reserveCapacity(header.nodeCount)
        parentIndices.reserveCapacity(header.nodeCount)
        firstChildIndices.reserveCapacity(header.nodeCount)

        bfsNodes.append(root)
        parentIndices.append(-1)
        firstChildIndices.append(0)

        var head = 0
        while head < bfsNodes.count {
            let node = bfsNodes[head]
            if !node.children.isEmpty {
                firstChildIndices[head] = UInt32(bfsNodes.count)
                let parentIdx32 = Int32(head)
                for child in node.children {
                    bfsNodes.append(child)
                    parentIndices.append(parentIdx32)
                    firstChildIndices.append(0)
                }
            }
            head += 1
        }

        let actualNodeCount = bfsNodes.count
        var finalHeader = header
        finalHeader.nodeCount = actualNodeCount

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let jsonHeader = try encoder.encode(finalHeader)
        guard jsonHeader.count <= Int(UInt32.max) else {
            throw DiskCacheError.ioFailure("Snapshot JSON header too large")
        }

        // Build UTF-8 name pool and record name offsets/lengths.
        var namePool = Data()
        namePool.reserveCapacity(actualNodeCount * 16)
        var nameOffsets: [UInt32] = []
        var nameLengths: [UInt16] = []
        nameOffsets.reserveCapacity(actualNodeCount)
        nameLengths.reserveCapacity(actualNodeCount)

        for node in bfsNodes {
            let utf8 = Array(node.name.utf8)
            let clippedLen = min(utf8.count, Int(UInt16.max))
            guard namePool.count <= Int(UInt32.max) - clippedLen else {
                throw DiskCacheError.ioFailure("Snapshot name pool exceeds 4 GB limit")
            }
            nameOffsets.append(UInt32(namePool.count))
            nameLengths.append(UInt16(clippedLen))
            if clippedLen > 0 {
                namePool.append(contentsOf: utf8.prefix(clippedLen))
            }
        }

        let unalignedTableOffset = 8 + jsonHeader.count
        let tableOffset = (unalignedTableOffset + 7) & ~7
        let padBytes = tableOffset - unalignedTableOffset
        let nodesOffset = tableOffset + tableHeaderSize
        let nodesBytes = actualNodeCount * nodeRecordSize
        let namesOffset = nodesOffset + nodesBytes
        let totalFileBytes = namesOffset + namePool.count

        var out = Data()
        out.reserveCapacity(totalFileBytes)

        appendUInt32(&out, DiskAtlasConstants.cacheMagic)
        appendUInt32(&out, UInt32(jsonHeader.count))
        out.append(jsonHeader)
        if padBytes > 0 {
            out.append(contentsOf: repeatElement(UInt8(0), count: padBytes))
        }

        appendUInt64(&out, UInt64(actualNodeCount))
        appendUInt64(&out, UInt64(namePool.count))
        appendUInt64(&out, UInt64(nodesOffset))
        appendUInt64(&out, UInt64(namesOffset))
        appendUInt64(&out, UInt64(totalFileBytes))
        appendUInt64(&out, 0)

        for i in 0..<actualNodeCount {
            let node = bfsNodes[i]
            appendUInt64(&out, node.size)
            appendInt64(&out, node.mtime)
            appendUInt64(&out, node.count)
            appendInt32(&out, parentIndices[i])
            appendUInt32(&out, firstChildIndices[i])
            appendUInt32(&out, UInt32(node.children.count))
            appendUInt32(&out, nameOffsets[i])
            appendUInt16(&out, nameLengths[i])
            out.append(node.flags.rawValue)
            out.append(0)
            appendUInt32(&out, 0)
        }

        out.append(namePool)

        let tmpPath = "\(destPath).tmp.\(getpid()).\(UUID().uuidString)"
        do {
            try out.write(to: URL(fileURLWithPath: tmpPath), options: [])
        } catch {
            try? FileManager.default.removeItem(atPath: tmpPath)
            throw DiskCacheError.ioFailure(error.localizedDescription)
        }

        if rename(tmpPath, destPath) != 0 {
            let err = String(cString: strerror(errno))
            try? FileManager.default.removeItem(atPath: tmpPath)
            throw DiskCacheError.ioFailure("rename failed: \(err)")
        }
    }

    private static func appendUInt16(_ data: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ data: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendInt32(_ data: inout Data, _ v: Int32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt64(_ data: inout Data, _ v: UInt64) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendInt64(_ data: inout Data, _ v: Int64) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    // MARK: - View, Children & Top Reports

    public func buildView(
        for targetPath: String,
        maxDepth: Int = DiskAtlasConstants.defaultMaxDepth,
        minRelativeSize: Double = DiskAtlasConstants.defaultMinRelativeSize,
        expandedPackages: Set<String> = []
    ) -> ViewResult? {
        guard let startIdx = find(targetPath) else { return nil }
        let totalSize = size(startIdx)
        let clampedRel = max(0.0, min(1.0, minRelativeSize))
        let minBytes: UInt64 = totalSize > 0 ? UInt64(max(1.0, Double(totalSize) * clampedRel)) : 0
        let depthCap = max(1, maxDepth)

        var emittedCount = 0

        func makeNode(idx: Int, depth: Int) -> ViewNode {
            emittedCount += 1
            let f = flags(idx)
            let kind = NodeKind.from(flags: f)
            let nodePath = path(idx)
            let nodeSize = size(idx)
            let nodeCountVal = Int(min(UInt64(Int.max), count(idx)))
            let nodeName: String
            if idx == 0 {
                let dp = VolumeInspector.displayPath(root)
                nodeName = dp == "/" ? "Macintosh HD" : (dp as NSString).lastPathComponent
            } else {
                nodeName = name(idx)
            }

            let isCollapsedPackage = (kind == .package && depth > 0 && !expandedPackages.contains(nodePath))
            let shouldExpand = depth < depthCap && kind.isContainer && !isCollapsedPackage

            var childNodes: [ViewNode] = []
            if shouldExpand {
                var smallerBytes: UInt64 = 0
                var smallerItems = 0
                var smallerFiles = 0

                for cIdx in children(idx) {
                    let cFlags = flags(cIdx)
                    let cKind = NodeKind.from(flags: cFlags)
                    let cSize = size(cIdx)
                    let cCountInt = Int(min(UInt64(Int.max), count(cIdx)))

                    if cKind == .small {
                        if minBytes == 0 || cSize >= minBytes {
                            emittedCount += 1
                            childNodes.append(ViewNode(
                                id: nodePath + "/__small__",
                                name: "small files",
                                path: nodePath,
                                size: cSize,
                                kind: .small,
                                itemCount: cCountInt,
                                fileCount: cCountInt,
                                isCloudOnly: cFlags.contains(.cloud)
                            ))
                        } else {
                            smallerBytes &+= cSize
                            smallerItems += cCountInt
                            smallerFiles += cCountInt
                        }
                        continue
                    }

                    if minBytes > 0 && cSize < minBytes {
                        smallerBytes &+= cSize
                        smallerItems += 1
                        smallerFiles += cCountInt
                    } else {
                        childNodes.append(makeNode(idx: cIdx, depth: depth + 1))
                    }
                }

                if smallerItems > 0 && smallerBytes > 0 {
                    emittedCount += 1
                    childNodes.append(ViewNode(
                        id: nodePath + "/__smaller__",
                        name: "smaller objects",
                        path: nodePath,
                        size: smallerBytes,
                        kind: .smaller,
                        itemCount: smallerItems,
                        fileCount: smallerFiles
                    ))
                }
            }

            return ViewNode(
                id: nodePath,
                name: nodeName,
                path: nodePath,
                size: nodeSize,
                kind: kind,
                itemCount: kind == .small ? nodeCountVal : 0,
                fileCount: nodeCountVal,
                isCloudOnly: f.contains(.cloud),
                children: childNodes
            )
        }

        let tree = makeNode(idx: startIdx, depth: 0)
        return ViewResult(
            path: VolumeInspector.displayPath(path(startIdx)),
            root: VolumeInspector.displayPath(root),
            scannedAt: header.scannedAt,
            ageSeconds: DiskFormat.ageSeconds(from: header.scannedAt),
            minBytes: minBytes,
            nodeCount: emittedCount,
            tree: tree
        )
    }

    public func directChildren(of targetPath: String, limit: Int = 500) -> [ChildEntry]? {
        guard let idx = find(targetPath) else { return nil }
        let parentPath = path(idx)
        let cap = max(0, limit)
        let childRange = children(idx)
        let slice = childRange.prefix(cap)

        var out: [ChildEntry] = []
        out.reserveCapacity(slice.count)

        for cIdx in slice {
            let f = flags(cIdx)
            let kind = NodeKind.from(flags: f)
            let cSize = size(cIdx)
            let cCountInt = Int(min(UInt64(Int.max), count(cIdx)))
            let isSmall = (kind == .small)
            let cPath = isSmall ? parentPath : path(cIdx)
            let cID = isSmall ? (parentPath + "/__small__") : cPath
            let cName = isSmall ? "small files" : name(cIdx)
            let itemCnt = isSmall ? cCountInt : (kind.isContainer ? children(cIdx).count : 0)

            out.append(ChildEntry(
                id: cID,
                name: cName,
                path: cPath,
                size: cSize,
                kind: kind,
                itemCount: itemCnt,
                fileCount: cCountInt,
                isCloudOnly: f.contains(.cloud)
            ))
        }
        return out
    }

    public func topReport(for targetPath: String, limit: Int = 15) -> TopReport? {
        guard let startIdx = find(targetPath) else { return nil }
        let cap = max(1, limit)

        // Direct children (already sorted descending by size).
        var topChildren: [TopItem] = []
        for cIdx in children(startIdx).prefix(cap) {
            let f = flags(cIdx)
            let kind = NodeKind.from(flags: f)
            let itemPath = kind == .small
                ? VolumeInspector.displayPath(path(startIdx)) + " (small files)"
                : VolumeInspector.displayPath(path(cIdx))
            topChildren.append(TopItem(path: itemPath, size: size(cIdx), kind: kind))
        }

        // Maintain bounded top-K arrays iteratively across the subtree.
        var largestFiles: [(idx: Int, size: UInt64)] = []
        var hotspots: [(idx: Int, size: UInt64)] = []
        largestFiles.reserveCapacity(cap + 1)
        hotspots.reserveCapacity(cap + 1)

        func insertTop(_ arr: inout [(idx: Int, size: UInt64)], idx: Int, val: UInt64) {
            if val == 0 { return }
            if arr.count == cap, let last = arr.last, val <= last.size { return }
            var pos = arr.count
            while pos > 0 && arr[pos - 1].size < val {
                pos -= 1
            }
            arr.insert((idx, val), at: pos)
            if arr.count > cap {
                arr.removeLast()
            }
        }

        var stack: [Int] = [startIdx]
        while let cur = stack.popLast() {
            let f = flags(cur)
            let kind = NodeKind.from(flags: f)
            if kind == .file {
                insertTop(&largestFiles, idx: cur, val: size(cur))
                continue
            }
            if kind.isContainer {
                var directFileBytes: UInt64 = 0
                for cIdx in children(cur) {
                    let cf = flags(cIdx)
                    let cKind = NodeKind.from(flags: cf)
                    if cKind == .file {
                        let s = size(cIdx)
                        directFileBytes &+= s
                        insertTop(&largestFiles, idx: cIdx, val: s)
                    } else if cKind == .small {
                        directFileBytes &+= size(cIdx)
                    } else if cKind.isContainer {
                        stack.append(cIdx)
                    }
                }
                if directFileBytes > 0 {
                    insertTop(&hotspots, idx: cur, val: directFileBytes)
                }
            }
        }

        return TopReport(
            path: VolumeInspector.displayPath(path(startIdx)),
            size: size(startIdx),
            files: count(startIdx),
            scannedAt: header.scannedAt,
            ageSeconds: DiskFormat.ageSeconds(from: header.scannedAt),
            children: topChildren,
            largestFiles: largestFiles.map {
                TopItem(path: VolumeInspector.displayPath(path($0.idx)), size: $0.size, kind: .file)
            },
            folderHotspots: hotspots.map {
                TopItem(path: VolumeInspector.displayPath(path($0.idx)), size: $0.size, kind: NodeKind.from(flags: flags($0.idx)))
            }
        )
    }
}
