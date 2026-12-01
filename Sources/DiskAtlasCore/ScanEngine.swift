import Darwin
import Dispatch
import Foundation
import UniformTypeIdentifiers

// MARK: - Internal Scan Tree Representation

internal final class ScanNode {
    var name: String
    var flags: NodeFlags
    var mtime: Int64
    var size: UInt64
    var count: UInt64
    var children: [ScanNode]

    init(
        name: String,
        flags: NodeFlags,
        mtime: Int64 = 0,
        size: UInt64 = 0,
        count: UInt64 = 0,
        children: [ScanNode] = []
    ) {
        self.name = name
        self.flags = flags
        self.mtime = mtime
        self.size = size
        self.count = count
        self.children = children
    }
}

internal struct ScanTreeSummary {
    let root: ScanNode
    let totalNodes: Int
    let totalItems: UInt64
    let restrictedFolders: Int
    let reusedFolders: Int
    let elapsedSeconds: Double
}

// MARK: - Thread-Safe Package Detector (UTI Cached)

internal final class PackageDetector: @unchecked Sendable {
    static let shared = PackageDetector()

    private let lock = NSLock()
    private var cache: [String: Bool] = [:]

    private init() {}

    func isPackage(name: String) -> Bool {
        guard let dotIdx = name.lastIndex(of: "."), dotIdx != name.startIndex else {
            return false
        }
        let afterDot = name.index(after: dotIdx)
        guard afterDot < name.endIndex else { return false }
        let ext = name[afterDot...].lowercased()
        if ext.isEmpty { return false }

        lock.lock()
        if let hit = cache[ext] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let result = (UTType(filenameExtension: ext, conformingTo: .package)?.isDeclared == true)
            || (UTType(filenameExtension: ext, conformingTo: .bundle)?.isDeclared == true)

        lock.lock()
        cache[ext] = result
        lock.unlock()
        return result
    }
}

// MARK: - Parallel Filesystem Scanner

public final class DiskScanner: @unchecked Sendable {
    private struct WorkItem {
        let node: ScanNode
        let path: String
        let prevIndex: Int?
    }

    private let cancelLock = NSLock()
    private var cancelledFlag: Bool = false

    private let queueCondition = NSCondition()
    private var workStack: [WorkItem] = []
    private var pendingCount: Int = 0

    private let hardlinkLock = NSLock()
    private var seenInodes: Set<UInt64> = []

    private let statsLock = NSLock()
    private var statItems: UInt64 = 0
    private var statBytes: UInt64 = 0
    private var statRestricted: Int = 0
    private var statReused: Int = 0
    private var lastProgressNanos: UInt64 = 0

    public init() {}

    public var isCancelled: Bool {
        cancelLock.lock()
        let v = cancelledFlag
        cancelLock.unlock()
        return v
    }

    public func cancel() {
        cancelLock.lock()
        cancelledFlag = true
        cancelLock.unlock()

        queueCondition.lock()
        queueCondition.broadcast()
        queueCondition.unlock()
    }

    /// Runs a full or quick-rescan walk rooted at `rootPath` and returns the rolled-up tree and statistics.
    internal func run(
        rootPath: String,
        threads: Int = max(4, ProcessInfo.processInfo.activeProcessorCount),
        keepFileBytes: UInt64 = DiskAtlasConstants.keepFileBytes,
        previousCache: DiskCache? = nil,
        quick: Bool = false,
        progress: ((ScanProgress) -> Void)? = nil
    ) throws -> ScanTreeSummary {
        let startNanos = DispatchTime.now().uptimeNanoseconds
        let normalizedRoot = DiskCache.normalizePath(rootPath)
        let displayRoot = VolumeInspector.displayPath(normalizedRoot)

        // Ensure calling thread also suppresses dataless cloud file materialization.
        Self.disableDatalessMaterializationOnCurrentThread()

        var rootStat = stat()
        guard lstat(normalizedRoot, &rootStat) == 0 else {
            throw DiskCacheError.unreadableRoot(normalizedRoot)
        }
        guard (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            throw DiskCacheError.notADirectory(normalizedRoot)
        }

        // Verify root can be opened before spawning workers.
        let probeFD = open(normalizedRoot, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if probeFD < 0 {
            throw DiskCacheError.unreadableRoot(normalizedRoot)
        }
        close(probeFD)

        let rootName = normalizedRoot == "/" ? "/" : (normalizedRoot as NSString).lastPathComponent
        var rootFlags: NodeFlags = [.dir]
        if normalizedRoot != "/" && PackageDetector.shared.isPackage(name: rootName) {
            rootFlags.insert(.package)
        }

        let rootNode = ScanNode(
            name: rootName,
            flags: rootFlags,
            mtime: Int64(rootStat.st_mtimespec.tv_sec)
        )

        let reuseCache: DiskCache? = (quick && previousCache?.root == normalizedRoot) ? previousCache : nil
        let initialPrevIdx: Int? = reuseCache != nil ? 0 : nil

        // Reset state for this run.
        statsLock.lock()
        statItems = 0
        statBytes = 0
        statRestricted = 0
        statReused = 0
        lastProgressNanos = startNanos
        statsLock.unlock()

        hardlinkLock.lock()
        seenInodes.removeAll(keepingCapacity: true)
        hardlinkLock.unlock()

        queueCondition.lock()
        workStack = [WorkItem(node: rootNode, path: normalizedRoot, prevIndex: initialPrevIdx)]
        pendingCount = 1
        queueCondition.unlock()

        let workerCount = max(1, min(threads, 32))
        let group = DispatchGroup()
        let workerQueue = DispatchQueue(
            label: "com.diskatlas.scanner.workers",
            qos: .utility,
            attributes: .concurrent
        )

        for _ in 0..<workerCount {
            group.enter()
            workerQueue.async {
                defer { group.leave() }
                self.workerLoop(
                    keepFileBytes: keepFileBytes,
                    previousCache: reuseCache,
                    rootPath: normalizedRoot,
                    displayRoot: displayRoot,
                    quick: quick,
                    startNanos: startNanos,
                    progress: progress
                )
            }
        }

        group.wait()

        if isCancelled {
            throw DiskCacheError.scanCancelled
        }

        let scanElapsed = Double(DispatchTime.now().uptimeNanoseconds - startNanos) / 1_000_000_000.0
        statsLock.lock()
        let finalItems = statItems
        let finalBytes = statBytes
        let finalReused = statReused
        statsLock.unlock()

        progress?(ScanProgress(
            state: .finalizing,
            root: normalizedRoot,
            displayRoot: displayRoot,
            items: finalItems,
            bytes: finalBytes,
            seconds: scanElapsed,
            reusedFolders: finalReused,
            quick: quick
        ))

        let rolled = Self.rollUpAndCount(root: rootNode)
        let totalElapsed = Double(DispatchTime.now().uptimeNanoseconds - startNanos) / 1_000_000_000.0

        return ScanTreeSummary(
            root: rootNode,
            totalNodes: rolled.nodeCount,
            totalItems: rolled.totalItems,
            restrictedFolders: rolled.restrictedCount,
            reusedFolders: finalReused,
            elapsedSeconds: totalElapsed
        )
    }

    // MARK: - Worker Loop

    private static func disableDatalessMaterializationOnCurrentThread() {
        _ = setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,
            IOPOL_SCOPE_THREAD,
            IOPOL_MATERIALIZE_DATALESS_FILES_OFF
        )
    }

    private func workerLoop(
        keepFileBytes: UInt64,
        previousCache: DiskCache?,
        rootPath: String,
        displayRoot: String,
        quick: Bool,
        startNanos: UInt64,
        progress: ((ScanProgress) -> Void)?
    ) {
        Self.disableDatalessMaterializationOnCurrentThread()

        let bufferSize = 128 * 1024
        let rawBuffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { rawBuffer.deallocate() }

        while true {
            queueCondition.lock()
            while workStack.isEmpty && pendingCount > 0 && !isCancelled {
                queueCondition.wait()
            }
            if isCancelled || pendingCount == 0 {
                queueCondition.unlock()
                return
            }
            let item = workStack.removeLast()
            queueCondition.unlock()

            let childWork = scanDirectory(
                item: item,
                rawBuffer: rawBuffer,
                bufferSize: bufferSize,
                keepFileBytes: keepFileBytes,
                previousCache: previousCache
            )

            queueCondition.lock()
            if !childWork.isEmpty && !isCancelled {
                workStack.append(contentsOf: childWork)
                pendingCount += childWork.count
            }
            pendingCount -= 1
            if !childWork.isEmpty || pendingCount == 0 || isCancelled {
                queueCondition.broadcast()
            }
            queueCondition.unlock()

            emitThrottledProgress(
                rootPath: rootPath,
                displayRoot: displayRoot,
                quick: quick,
                startNanos: startNanos,
                progress: progress
            )
        }
    }

    // MARK: - Single Directory Scan

    private func scanDirectory(
        item: WorkItem,
        rawBuffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        keepFileBytes: UInt64,
        previousCache: DiskCache?
    ) -> [WorkItem] {
        if isCancelled { return [] }

        // Quick-rescan fast path: reuse direct listing if directory mtime matches previous snapshot.
        if let prev = previousCache, let oldIdx = item.prevIndex {
            let oldFlags = prev.flags(oldIdx)
            if !oldFlags.contains(.restricted) && !oldFlags.contains(.mount) {
                var st = stat()
                if lstat(item.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                    let curMtime = Int64(st.st_mtimespec.tv_sec)
                    let oldMtime = prev.mtime(oldIdx)
                    if curMtime != 0 && curMtime == oldMtime {
                        return reuseDirectory(item: item, curMtime: curMtime, prev: prev, oldIdx: oldIdx)
                    }
                }
            }
        }

        let fd = open(item.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            item.node.flags.insert(.restricted)
            addStats(items: 0, bytes: 0, restricted: 1, reused: 0)
            return []
        }
        defer { close(fd) }

        var dirStat = stat()
        if fstat(fd, &dirStat) == 0 {
            item.node.mtime = Int64(dirStat.st_mtimespec.tv_sec)
        }

        // Build lookup map of previous child directories if we have a previous snapshot node.
        var prevChildDirByName: [String: Int] = [:]
        if let prev = previousCache, let oldIdx = item.prevIndex {
            let childRange = prev.children(oldIdx)
            if !childRange.isEmpty {
                prevChildDirByName.reserveCapacity(childRange.count)
                for cIdx in childRange where prev.flags(cIdx).contains(.dir) {
                    prevChildDirByName[prev.name(cIdx)] = cIdx
                }
            }
        }

        var alist = attrlist()
        alist.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        alist.commonattr = UInt32(ATTR_CMN_RETURNED_ATTRS)
            | UInt32(ATTR_CMN_ERROR)
            | UInt32(ATTR_CMN_NAME)
            | UInt32(ATTR_CMN_OBJTYPE)
            | UInt32(ATTR_CMN_MODTIME)
            | UInt32(ATTR_CMN_FLAGS)
            | UInt32(ATTR_CMN_FILEID)
        alist.dirattr = UInt32(ATTR_DIR_MOUNTSTATUS)
        alist.fileattr = UInt32(ATTR_FILE_LINKCOUNT)
            | UInt32(ATTR_FILE_ALLOCSIZE)

        var directChildren: [ScanNode] = []
        var childWork: [WorkItem] = []
        var smallBytes: UInt64 = 0
        var smallCount: UInt64 = 0
        var localItems: UInt64 = 0
        var localBytes: UInt64 = 0

        let pathPrefix = item.path == "/" ? "/" : item.path + "/"

        while !isCancelled {
            let count = getattrlistbulk(fd, &alist, rawBuffer, bufferSize, 0)
            if count < 0 {
                if errno == EINTR { continue }
                break
            }
            if count == 0 { break }

            var entryOffset = 0
            for _ in 0..<Int(count) {
                if isCancelled { break }
                guard entryOffset + 4 <= bufferSize else { break }
                let entryLen = Int(rawBuffer.loadUnaligned(fromByteOffset: entryOffset, as: UInt32.self))
                guard entryLen >= 4, entryOffset + entryLen <= bufferSize else { break }
                let entryEnd = entryOffset + entryLen
                var cursor = entryOffset + 4
                defer { entryOffset = entryEnd }

                // 1. ATTR_CMN_RETURNED_ATTRS (always first)
                let attrSetSize = MemoryLayout<attribute_set_t>.size
                guard cursor + attrSetSize <= entryEnd else { continue }
                let returned = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: attribute_set_t.self)
                cursor += attrSetSize

                // 2. ATTR_CMN_ERROR (present immediately after RETURNED_ATTRS only if entry failed)
                if (returned.commonattr & UInt32(ATTR_CMN_ERROR)) != 0 {
                    continue
                }

                // 3. ATTR_CMN_NAME
                var entryName = ""
                if (returned.commonattr & UInt32(ATTR_CMN_NAME)) != 0 {
                    let refSize = MemoryLayout<attrreference_t>.size
                    guard cursor + refSize <= entryEnd else { continue }
                    let nameFieldOffset = cursor
                    let nameRef = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: attrreference_t.self)
                    cursor += refSize

                    let dataOffset = Int(nameRef.attr_dataoffset)
                    let dataLen = Int(nameRef.attr_length)
                    let nameStart = nameFieldOffset + dataOffset
                    if dataLen > 0, nameStart >= entryOffset, nameStart + dataLen <= entryEnd {
                        let ptr = rawBuffer.advanced(by: nameStart).assumingMemoryBound(to: UInt8.self)
                        var strLen = dataLen
                        while strLen > 0 && ptr[strLen - 1] == 0 {
                            strLen -= 1
                        }
                        if strLen > 0 {
                            let bytes = UnsafeBufferPointer(start: ptr, count: strLen)
                            entryName = String(decoding: bytes, as: UTF8.self)
                        }
                    }
                }
                if entryName.isEmpty || entryName == "." || entryName == ".." {
                    continue
                }

                // 4. ATTR_CMN_OBJTYPE
                var objType: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_OBJTYPE)) != 0 {
                    guard cursor + 4 <= entryEnd else { continue }
                    objType = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                    cursor += 4
                }

                // 5. ATTR_CMN_MODTIME
                var modSec: Int64 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_MODTIME)) != 0 {
                    let tsSize = MemoryLayout<timespec>.size
                    guard cursor + tsSize <= entryEnd else { continue }
                    let ts = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: timespec.self)
                    modSec = Int64(ts.tv_sec)
                    cursor += tsSize
                }

                // 6. ATTR_CMN_FLAGS
                var bsdFlags: UInt32 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FLAGS)) != 0 {
                    guard cursor + 4 <= entryEnd else { continue }
                    bsdFlags = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                    cursor += 4
                }

                // 7. ATTR_CMN_FILEID
                var fileID: UInt64 = 0
                if (returned.commonattr & UInt32(ATTR_CMN_FILEID)) != 0 {
                    guard cursor + 8 <= entryEnd else { continue }
                    fileID = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: UInt64.self)
                    cursor += 8
                }

                // 8. ATTR_DIR_MOUNTSTATUS
                var mountStatus: UInt32 = 0
                if (returned.dirattr & UInt32(ATTR_DIR_MOUNTSTATUS)) != 0 {
                    guard cursor + 4 <= entryEnd else { continue }
                    mountStatus = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                    cursor += 4
                }

                // 9. ATTR_FILE_LINKCOUNT
                var linkCount: UInt32 = 1
                if (returned.fileattr & UInt32(ATTR_FILE_LINKCOUNT)) != 0 {
                    guard cursor + 4 <= entryEnd else { continue }
                    linkCount = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
                    cursor += 4
                }

                // 10. ATTR_FILE_ALLOCSIZE
                var allocSize: UInt64 = 0
                if (returned.fileattr & UInt32(ATTR_FILE_ALLOCSIZE)) != 0 {
                    guard cursor + 8 <= entryEnd else { continue }
                    let rawSize = rawBuffer.loadUnaligned(fromByteOffset: cursor, as: off_t.self)
                    allocSize = rawSize > 0 ? UInt64(rawSize) : 0
                    cursor += 8
                }

                let isDataless = (bsdFlags & UInt32(SF_DATALESS)) != 0

                if objType == VDIR.rawValue {
                    let isMountPoint = (mountStatus & (UInt32(DIR_MNTSTATUS_MNTPOINT) | UInt32(DIR_MNTSTATUS_TRIGGER))) != 0
                    if isMountPoint {
                        var flags: NodeFlags = [.dir, .mount]
                        if isDataless { flags.insert(.cloud) }
                        directChildren.append(ScanNode(name: entryName, flags: flags, mtime: modSec, size: 0, count: 0))
                        localItems &+= 1
                        continue
                    }

                    var dirFlags: NodeFlags = [.dir]
                    if PackageDetector.shared.isPackage(name: entryName) {
                        dirFlags.insert(.package)
                    }
                    if isDataless {
                        dirFlags.insert(.cloud)
                    }
                    let childNode = ScanNode(name: entryName, flags: dirFlags, mtime: modSec)
                    directChildren.append(childNode)
                    let childPath = pathPrefix + entryName
                    childWork.append(WorkItem(
                        node: childNode,
                        path: childPath,
                        prevIndex: prevChildDirByName[entryName]
                    ))
                    localItems &+= 1
                } else if objType == VREG.rawValue {
                    if linkCount > 1 && fileID != 0 {
                        hardlinkLock.lock()
                        let inserted = seenInodes.insert(fileID).inserted
                        hardlinkLock.unlock()
                        if !inserted {
                            continue
                        }
                    }

                    localItems &+= 1
                    localBytes &+= allocSize

                    if allocSize < keepFileBytes {
                        smallBytes &+= allocSize
                        smallCount &+= 1
                    } else {
                        var fileFlags: NodeFlags = []
                        if isDataless { fileFlags.insert(.cloud) }
                        directChildren.append(ScanNode(
                            name: entryName,
                            flags: fileFlags,
                            mtime: modSec,
                            size: allocSize,
                            count: 1
                        ))
                    }
                }
            }
        }

        if smallCount > 0 {
            directChildren.append(ScanNode(
                name: "small files",
                flags: [.small],
                mtime: 0,
                size: smallBytes,
                count: smallCount
            ))
        }

        item.node.children = directChildren
        addStats(items: localItems, bytes: localBytes, restricted: 0, reused: 0)
        return childWork
    }

    private func reuseDirectory(
        item: WorkItem,
        curMtime: Int64,
        prev: DiskCache,
        oldIdx: Int
    ) -> [WorkItem] {
        item.node.mtime = curMtime
        item.node.flags = prev.flags(oldIdx)

        let childRange = prev.children(oldIdx)
        var directChildren: [ScanNode] = []
        directChildren.reserveCapacity(childRange.count)
        var childWork: [WorkItem] = []

        var localItems: UInt64 = 0
        var localBytes: UInt64 = 0
        let pathPrefix = item.path == "/" ? "/" : item.path + "/"

        for cIdx in childRange {
            let cFlags = prev.flags(cIdx)
            let cName = prev.name(cIdx)
            let cMtime = prev.mtime(cIdx)

            if cFlags.contains(.mount) {
                directChildren.append(ScanNode(name: cName, flags: cFlags, mtime: cMtime, size: 0, count: 0))
                localItems &+= 1
            } else if cFlags.contains(.dir) {
                let childNode = ScanNode(name: cName, flags: cFlags, mtime: cMtime)
                directChildren.append(childNode)
                childWork.append(WorkItem(
                    node: childNode,
                    path: pathPrefix + cName,
                    prevIndex: cIdx
                ))
                localItems &+= 1
            } else {
                let cSize = prev.size(cIdx)
                let cCount = prev.count(cIdx)
                directChildren.append(ScanNode(
                    name: cName,
                    flags: cFlags,
                    mtime: cMtime,
                    size: cSize,
                    count: cCount
                ))
                localItems &+= max(1, cCount)
                localBytes &+= cSize
            }
        }

        item.node.children = directChildren
        addStats(items: localItems, bytes: localBytes, restricted: 0, reused: 1)
        return childWork
    }

    // MARK: - Counters & Progress

    private func addStats(items: UInt64, bytes: UInt64, restricted: Int, reused: Int) {
        statsLock.lock()
        statItems &+= items
        statBytes &+= bytes
        statRestricted += restricted
        statReused += reused
        statsLock.unlock()
    }

    private func emitThrottledProgress(
        rootPath: String,
        displayRoot: String,
        quick: Bool,
        startNanos: UInt64,
        progress: ((ScanProgress) -> Void)?
    ) {
        guard let progress else { return }
        statsLock.lock()
        // Read the clock under the lock: if `now` were sampled before locking, another
        // worker could store a later timestamp first and `now - lastProgressNanos` would
        // underflow (UInt64) and trap.
        let now = DispatchTime.now().uptimeNanoseconds
        let shouldEmit = now >= lastProgressNanos && (now - lastProgressNanos) >= 100_000_000 // 100 ms
        guard shouldEmit else {
            statsLock.unlock()
            return
        }
        lastProgressNanos = now
        let snapItems = statItems
        let snapBytes = statBytes
        let snapReused = statReused
        statsLock.unlock()

        let secs = Double(now - startNanos) / 1_000_000_000.0
        progress(ScanProgress(
            state: .scanning,
            root: rootPath,
            displayRoot: displayRoot,
            items: snapItems,
            bytes: snapBytes,
            seconds: secs,
            reusedFolders: snapReused,
            quick: quick
        ))
    }

    // MARK: - Iterative Post-Order Rollup

    internal struct RollupMetrics {
        let nodeCount: Int
        let totalItems: UInt64
        let restrictedCount: Int
    }

    internal static func rollUpAndCount(root: ScanNode) -> RollupMetrics {
        var order: [ScanNode] = []
        var stack: [ScanNode] = [root]
        while let current = stack.popLast() {
            order.append(current)
            for child in current.children {
                stack.append(child)
            }
        }

        var restrictedCount = 0
        var totalItems: UInt64 = 0

        for node in order.reversed() {
            if node.flags.contains(.restricted) {
                restrictedCount += 1
            }
            if node.flags.contains(.dir) && !node.flags.contains(.mount) {
                if !node.children.isEmpty {
                    node.children.sort { lhs, rhs in
                        if lhs.size != rhs.size { return lhs.size > rhs.size }
                        return lhs.name < rhs.name
                    }
                    var sumSize: UInt64 = 0
                    var sumCount: UInt64 = 0
                    for child in node.children {
                        sumSize &+= child.size
                        sumCount &+= child.count
                    }
                    node.size = sumSize
                    node.count = sumCount
                } else {
                    node.size = 0
                    node.count = 0
                }
                totalItems &+= 1
            } else if node.flags.contains(.small) {
                totalItems &+= node.count
            } else if node.flags.contains(.mount) {
                totalItems &+= 1
            } else {
                // Regular file
                totalItems &+= max(1, node.count)
            }
        }

        return RollupMetrics(
            nodeCount: order.count,
            totalItems: totalItems,
            restrictedCount: restrictedCount
        )
    }
}
