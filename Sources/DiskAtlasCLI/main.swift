import Darwin
import DiskAtlasCore
import Foundation

// MARK: - CLI helpers

private var args = Array(CommandLine.arguments.dropFirst())

private func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) {
        args.remove(at: i)
        return true
    }
    return false
}

private func opt(_ name: String) -> String? {
    if let i = args.firstIndex(of: name), i + 1 < args.count {
        let v = args[i + 1]
        args.removeSubrange(i...(i + 1))
        return v
    }
    return nil
}

private func jsonString(_ v: Any) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.withoutEscapingSlashes]) else {
        return "{}"
    }
    return String(decoding: d, as: UTF8.self)
}

private func fail(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
    exit(code)
}

private func writeProgressFile(_ root: String, _ v: [String: Any]) {
    try? FileManager.default.createDirectory(atPath: DiskAtlasConstants.cacheDir, withIntermediateDirectories: true)
    let p = DiskCache.progressPath(for: root)
    try? jsonString(v).write(toFile: p + ".tmp", atomically: false, encoding: .utf8)
    _ = rename(p + ".tmp", p)
}

private func readProgressFile(_ root: String) -> [String: Any]? {
    guard let d = FileManager.default.contents(atPath: DiskCache.progressPath(for: root)) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
}

private func isScanRunning(_ root: String) -> Bool {
    guard let p = readProgressFile(root),
          (p["state"] as? String) == "scanning",
          let pid = p["pid"] as? Int,
          pid != Int(getpid()) else {
        return false
    }
    return kill(pid_t(pid), 0) == 0
}

private func viewNodeDict(_ node: ViewNode) -> [String: Any] {
    var o: [String: Any] = ["n": node.name, "s": node.size, "k": node.kind.rawValue]
    if node.isCloudOnly { o["cloud"] = true }
    if node.itemCount > 0 { o["x"] = node.itemCount }
    if node.fileCount > 0 { o["files"] = node.fileCount }
    if !node.children.isEmpty { o["c"] = node.children.map(viewNodeDict) }
    return o
}

// MARK: - Commands

private func cmdScan() {
    let detach = flag("--detach")
    let quick = flag("--quick")
    _ = flag("--wait")
    let threads = Int(opt("--threads") ?? "") ?? max(4, ProcessInfo.processInfo.activeProcessorCount)
    let root = VolumeInspector.resolvePath(args.first ?? DiskAtlasConstants.dataRoot)

    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else {
        fail("not a folder: \(root)")
    }

    if let existing = DiskCache.cache(covering: root), existing.root != root, !detach {
        let start = Date()
        do {
            let updated = try existing.rescanSubtree(at: root, threads: threads)
            let result: [String: Any] = [
                "state": "done",
                "root": VolumeInspector.displayPath(updated.root),
                "rescanned": VolumeInspector.displayPath(root),
                "size": updated.size(0),
                "seconds": Date().timeIntervalSince(start),
            ]
            writeProgressFile(updated.root, result)
            print(jsonString(result))
            return
        } catch {
            fail("\(error)")
        }
    }

    if isScanRunning(root) {
        print(jsonString(["state": "scanning", "root": VolumeInspector.displayPath(root), "note": "a scan of this folder is already running"]))
        return
    }

    if detach {
        let exe = Bundle.main.executablePath ?? CommandLine.arguments[0]
        var a = [exe, "scan", root, "--threads", String(threads)]
        if quick { a.append("--quick") }
        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var fa: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&fa)
        defer { posix_spawn_file_actions_destroy(&fa) }
        let log = DiskAtlasConstants.cacheDir + "/scan.log"
        try? FileManager.default.createDirectory(atPath: DiskAtlasConstants.cacheDir, withIntermediateDirectories: true)
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_addopen(&fa, 2, log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        var pid: pid_t = 0
        let cargs = a.map { strdup($0) } + [nil]
        defer { for ptr in cargs where ptr != nil { free(ptr) } }
        let rc = posix_spawn(&pid, exe, &fa, &attr, cargs, environ)
        if rc != 0 { fail("could not start scan: \(String(cString: strerror(rc)))") }
        writeProgressFile(root, ["state": "scanning", "root": root, "pid": Int(pid), "items": 0, "bytes": 0, "seconds": 0])
        print(jsonString(["state": "scanning", "root": VolumeInspector.displayPath(root), "pid": Int(pid)]))
        return
    }

    let pid = Int(getpid())
    do {
        let cache = try DiskCache.performScan(root: root, quick: quick, threads: threads, progress: { prog in
            writeProgressFile(root, [
                "state": prog.state.rawValue,
                "root": root,
                "pid": pid,
                "items": prog.items,
                "bytes": prog.bytes,
                "seconds": prog.seconds,
            ])
        })
        let result: [String: Any] = [
            "state": "done",
            "root": VolumeInspector.displayPath(cache.root),
            "size": DiskFormat.humanBytes(cache.size(0)),
            "bytes": cache.size(0),
            "items": cache.header.items,
            "nodes": cache.nodeCount,
            "restricted": cache.header.restricted,
            "seconds": cache.header.seconds,
            "scannedAt": cache.header.scannedAt,
            "quick": quick,
        ]
        writeProgressFile(root, result)
        print(jsonString(result))
    } catch {
        writeProgressFile(root, ["state": "error", "root": root, "error": "\(error)"])
        fail("\(error)")
    }
}

private func cmdStatus() {
    let root = VolumeInspector.resolvePath(args.first ?? DiskAtlasConstants.dataRoot)
    var p = readProgressFile(root) ?? ["state": "none", "root": root]
    if (p["state"] as? String) == "scanning",
       let pid = p["pid"] as? Int,
       kill(pid_t(pid), 0) != 0 {
        p["state"] = "error"
        p["error"] = "scan stopped"
    }
    if let c = DiskCache(root: root) {
        p["scannedAt"] = c.header.scannedAt
        p["ageSeconds"] = DiskFormat.ageSeconds(from: c.header.scannedAt)
    }
    p["root"] = VolumeInspector.displayPath(root)
    print(jsonString(p))
}

private func cmdView() {
    let depth = Int(opt("--depth") ?? "") ?? DiskAtlasConstants.defaultMaxDepth
    let minRel = Double(opt("--min") ?? "") ?? DiskAtlasConstants.defaultMinRelativeSize
    let expand = Set((opt("--expand") ?? "").split(separator: ",").map { VolumeInspector.resolvePath(String($0)) })
    let path = VolumeInspector.resolvePath(args.first ?? DiskAtlasConstants.dataRoot)
    guard let c = DiskCache.cache(covering: path) else {
        fail("no scan covers \(VolumeInspector.displayPath(path)). Run: diskatlas scan", code: 3)
    }
    guard let view = c.buildView(for: path, maxDepth: depth, minRelativeSize: minRel, expandedPackages: expand) else {
        fail("not found in the scan: \(VolumeInspector.displayPath(path))", code: 4)
    }
    print(jsonString([
        "path": view.path,
        "root": view.root,
        "scannedAt": view.scannedAt,
        "ageSeconds": view.ageSeconds,
        "minBytes": view.minBytes,
        "nodes": view.nodeCount,
        "tree": viewNodeDict(view.tree),
    ]))
}

private func cmdChildren() {
    let limit = Int(opt("--limit") ?? "") ?? 500
    let path = VolumeInspector.resolvePath(args.first ?? DiskAtlasConstants.dataRoot)
    guard let c = DiskCache.cache(covering: path) else {
        fail("no scan covers \(VolumeInspector.displayPath(path))", code: 3)
    }
    guard let idx = c.find(path), let rows = c.directChildren(of: path, limit: limit) else {
        fail("not found in the scan: \(VolumeInspector.displayPath(path))", code: 4)
    }
    let out: [[String: Any]] = rows.map { r in
        var o: [String: Any] = ["n": r.name, "s": r.size, "k": r.kind.rawValue]
        if r.itemCount > 0 { o["x"] = r.itemCount }
        if r.fileCount > 0 { o["files"] = r.fileCount }
        if r.isCloudOnly { o["cloud"] = true }
        return o
    }
    print(jsonString(["path": VolumeInspector.displayPath(path), "size": c.size(idx), "total": c.children(idx).count, "children": out]))
}

private func cmdTop() {
    let limit = Int(opt("--limit") ?? "") ?? 15
    let asJSON = flag("--json")
    let path = VolumeInspector.resolvePath(args.first ?? DiskAtlasConstants.dataRoot)
    guard let c = DiskCache.cache(covering: path) else {
        fail("no scan covers \(VolumeInspector.displayPath(path)). Run: diskatlas scan --wait", code: 3)
    }
    guard let report = c.topReport(for: path, limit: limit) else {
        fail("not found in the scan: \(VolumeInspector.displayPath(path)). Run: diskatlas scan \(VolumeInspector.displayPath(path))", code: 4)
    }
    if asJSON {
        print(jsonString([
            "path": report.path,
            "size": report.size,
            "files": report.files,
            "scannedAt": report.scannedAt,
            "ageSeconds": report.ageSeconds,
            "children": report.children.map { ["path": $0.path, "size": $0.size, "kind": $0.kind.rawValue] },
            "largestFiles": report.largestFiles.map { ["path": $0.path, "size": $0.size] },
            "folderHotspots": report.folderHotspots.map { ["path": $0.path, "directFileBytes": $0.size] },
        ]))
        return
    }
    print("\(report.path)  \(DiskFormat.humanBytes(report.size))  in \(report.files) files  (scanned \(DiskFormat.relativeAge(from: report.scannedAt)))\n")
    print("Biggest items here:")
    for k in report.children {
        print(String(format: "  %10@  %@%@", DiskFormat.humanBytes(k.size), k.path, k.kind.isContainer ? "/" : ""))
    }
    print("\nLargest files anywhere below:")
    for f in report.largestFiles {
        print(String(format: "  %10@  %@", DiskFormat.humanBytes(f.size), f.path))
    }
    print("\nFolders holding the most bytes directly (not counting subfolders):")
    for h in report.folderHotspots {
        print(String(format: "  %10@  %@/", DiskFormat.humanBytes(h.size), h.path))
    }
}

private func cmdSummary() {
    let asJSON = flag("--json")
    let path = args.first ?? DiskAtlasConstants.dataRoot
    guard let s = VolumeInspector.summary(for: path) else {
        fail("statfs failed for \(path)")
    }
    if asJSON {
        var o: [String: Any] = [
            "path": s.path,
            "mount": s.mount,
            "device": s.device,
            "total": s.total,
            "used": s.used,
            "free": s.free,
            "purgeable": s.purgeable,
            "freePlusPurgeable": s.freePlusPurgeable,
            "otherVolumes": s.otherVolumes.map { ["name": $0.name, "roles": $0.roles, "device": $0.device, "size": $0.size] },
            "otherVolumesBytes": s.otherVolumesBytes,
            "volumeUsed": s.volumeUsed,
            "snapshots": s.snapshots,
        ]
        if let sc = s.scanned { o["scanned"] = sc }
        if let sr = s.scanRoot { o["scanRoot"] = sr }
        if let h = s.hidden { o["hidden"] = h }
        if let rf = s.restrictedFolders { o["restrictedFolders"] = rf }
        if let at = s.scannedAt { o["scannedAt"] = at }
        print(jsonString(o))
        return
    }
    print("\(s.mount)  \(DiskFormat.humanBytes(s.total)) disk, \(DiskFormat.humanBytes(s.used)) used, \(DiskFormat.humanBytes(s.free)) free (\(DiskFormat.humanBytes(s.freePlusPurgeable)) with purgeable)")
    if let sc = s.scanned { print("  files found by the scan: \(DiskFormat.humanBytes(sc))") }
    if let h = s.hidden { print("  hidden (used but not seen as files): \(DiskFormat.humanBytes(h))") }
    print("  other volumes on this disk: \(DiskFormat.humanBytes(s.otherVolumesBytes))")
    for v in s.otherVolumes.prefix(8) {
        print("    \(DiskFormat.humanBytes(v.size))  \(v.name)")
    }
    print("  local snapshots: \(s.snapshots.count)")
}

private func cmdVolumes() {
    let vols = VolumeInspector.mountedVolumes()
    let out: [[String: Any]] = vols.map { v in
        var o: [String: Any] = [
            "name": v.name,
            "path": v.displayPath,
            "total": v.totalBytes,
            "free": v.freeBytes,
            "purgeable": v.purgeableBytes,
            "ejectable": v.isEjectable,
            "internal": v.isInternal,
            "local": v.isLocal,
            "scanning": isScanRunning(v.scanPath),
        ]
        if let at = v.scannedAt { o["scannedAt"] = at }
        return o
    }
    print(jsonString(out))
}

private func cmdSizes() {
    var out: [String: Any] = [:]
    var caches: [String: DiskCache] = [:]
    for raw in args {
        let p = VolumeInspector.resolvePath(raw)
        let c = caches.values.first(where: { p == $0.root || p.hasPrefix($0.root + "/") }) ?? DiskCache.cache(covering: p)
        guard let cache = c else { continue }
        caches[cache.root] = cache
        if let i = cache.find(p) { out[raw] = cache.size(i) }
    }
    print(jsonString(out))
}

private func usage() -> Never {
    print("""
    diskatlas: fast sunburst disk scanner and cache CLI (shared with DiskAtlas.app)

      scan [path] [--quick] [--detach] [--threads N]   scan (default: the whole Data volume)
      status [path]                                    scan progress and age, JSON
      top [path] [--limit N] [--json]                  biggest items, largest files, folder hotspots
      summary [path] [--json]                          free, purgeable, APFS volumes, snapshots, hidden
      view [path] [--depth N] [--min F] [--expand p,q] pruned sunburst tree, JSON
      children <path> [--limit N]                      every item in one folder, JSON
      volumes                                          mounted volumes, JSON
      sizes <path>...                                  cached sizes of several folders, JSON

    Cache: \(DiskAtlasConstants.cacheDir)
    """)
    exit(0)
}

guard let cmd = args.first else { usage() }
args.removeFirst()

switch cmd {
case "scan": cmdScan()
case "status": cmdStatus()
case "view": cmdView()
case "children": cmdChildren()
case "top": cmdTop()
case "summary": cmdSummary()
case "volumes": cmdVolumes()
case "sizes": cmdSizes()
case "-h", "--help", "help": usage()
default: fail("unknown command: \(cmd). Try --help")
}
