import DiskAtlasCore
import Foundation

func check(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func testScanCacheViewAndRescanSubtree() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("diskatlas-test-\(UUID().uuidString)")
    let tmpRoot = base.appendingPathComponent("fixture")
    let tmpCache = base.appendingPathComponent("cache")
    try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tmpCache, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    let dirA = tmpRoot.appendingPathComponent("BigFolder")
    let dirB = tmpRoot.appendingPathComponent("AppBundle.app")
    let dirC = tmpRoot.appendingPathComponent("TinyFolder")
    try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dirC, withIntermediateDirectories: true)

    try Data(repeating: 0xAB, count: 1_500_000).write(to: dirA.appendingPathComponent("video.bin"))
    try Data(repeating: 0xCD, count: 500_000).write(to: dirB.appendingPathComponent("binary.bin"))
    try Data(repeating: 0xEF, count: 12_000).write(to: dirC.appendingPathComponent("note.txt"))

    // Hardlink inside BigFolder should only be counted once.
    try FileManager.default.linkItem(
        at: dirA.appendingPathComponent("video.bin"),
        to: dirA.appendingPathComponent("video-hardlink.bin")
    )

    let cache = try DiskCache.performScan(root: tmpRoot.path, quick: false, threads: 4, cacheDir: tmpCache.path)
    check(cache.size(0) > 1_900_000, "cache total should exceed 1.9 MB, got \(cache.size(0))")
    check(cache.size(0) < 2_600_000, "hardlink must not double-count, got \(cache.size(0))")

    guard let view = cache.buildView(for: cache.root) else {
        check(false, "buildView returned nil")
        return
    }
    check(view.tree.children.first?.name == "BigFolder", "largest child should be BigFolder")

    guard let pkg = view.tree.children.first(where: { $0.name == "AppBundle.app" }) else {
        check(false, "AppBundle.app missing from view")
        return
    }
    check(pkg.kind == .package, "AppBundle.app should have kind .package")
    check(pkg.children.isEmpty, "package should be collapsed by default")

    guard let expanded = cache.buildView(for: cache.root, expandedPackages: [pkg.path]),
          let expandedPkg = expanded.tree.children.first(where: { $0.name == "AppBundle.app" }) else {
        check(false, "expanded package view failed")
        return
    }
    check(!expandedPkg.children.isEmpty, "expanded package should reveal children")

    // Quick rescan should reuse unchanged folders
    let quickCache = try DiskCache.performScan(root: tmpRoot.path, quick: true, threads: 4, cacheDir: tmpCache.path)
    check(quickCache.size(0) == cache.size(0), "quick rescan size mismatch: \(quickCache.size(0)) vs \(cache.size(0))")

    // Delete video.bin + hardlink and splice-rescan BigFolder
    let beforeTotal = cache.size(0)
    try FileManager.default.removeItem(at: dirA.appendingPathComponent("video.bin"))
    try FileManager.default.removeItem(at: dirA.appendingPathComponent("video-hardlink.bin"))
    let updated = try cache.rescanSubtree(at: dirA.path, threads: 4)
    check(updated.size(0) < beforeTotal - 1_000_000, "rescanSubtree did not reduce total size")
    print("PASS: testScanCacheViewAndRescanSubtree")
}

func testSunburstLayoutGeometryAndHitTesting() {
    let tree = ViewNode(
        id: "/",
        name: "Macintosh HD",
        path: "/",
        size: 1_000,
        kind: .dir,
        children: [
            ViewNode(
                id: "/Users",
                name: "Users",
                path: "/Users",
                size: 700,
                kind: .dir,
                children: [
                    ViewNode(id: "/Users/me", name: "me", path: "/Users/me", size: 600, kind: .dir)
                ]
            ),
            ViewNode(id: "/System", name: "System", path: "/System", size: 300, kind: .dir),
        ]
    )

    let layout = SunburstLayout(tree: tree)
    check(layout.segments.count == 3, "expected 3 segments, got \(layout.segments.count)")
    check(layout.hitTest(dx: 0, dy: 0, scale: 1.0) == .center, "origin should hit center")
    check(layout.hitTest(dx: 35, dy: 0, scale: 1.0) == .center, "r=35 should hit center")
    check(layout.hitTest(dx: 300, dy: 0, scale: 1.0) == .outside, "r=300 should hit outside")

    let usersSeg = layout.segments.first { $0.node.name == "Users" }!
    let rMid = (usersSeg.innerRadius + usersSeg.outerRadius) * 0.5
    let hit = layout.hitTest(dx: cos(usersSeg.midAngle) * rMid, dy: sin(usersSeg.midAngle) * rMid, scale: 1.0)
    check(hit == .segment(usersSeg), "midpoint of Users should hit Users segment")

    let sysSeg = layout.segments.first { $0.node.name == "System" }!
    let sysHit = layout.hitTest(dx: cos(sysSeg.midAngle) * rMid, dy: sin(sysSeg.midAngle) * rMid, scale: 1.0)
    check(sysHit == .segment(sysSeg), "midpoint of System should hit System segment")
    check(layout.topLevelNodes.count == 2, "expected 2 topLevelNodes")
    print("PASS: testSunburstLayoutGeometryAndHitTesting")
}

func testCorruptCacheIsRejectedSafely() throws {
    let tmpCache = FileManager.default.temporaryDirectory.appendingPathComponent("diskatlas-corrupt-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpCache, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpCache) }

    let root = "/tmp/fake-root"
    let path = DiskCache.cachePath(for: root, cacheDir: tmpCache.path)

    // Wrong magic
    try Data("BADMAGIC12345678".utf8).write(to: URL(fileURLWithPath: path))
    check(DiskCache(root: root, cacheDir: tmpCache.path) == nil, "wrong magic must return nil")

    // Right magic but truncated header length
    var truncated = Data()
    var magic = DiskAtlasConstants.cacheMagic
    var hl: UInt32 = 99999
    truncated.append(Data(bytes: &magic, count: 4))
    truncated.append(Data(bytes: &hl, count: 4))
    truncated.append(Data("{}".utf8))
    try truncated.write(to: URL(fileURLWithPath: path))
    check(DiskCache(root: root, cacheDir: tmpCache.path) == nil, "truncated header must return nil")
    print("PASS: testCorruptCacheIsRejectedSafely")
}

do {
    try testScanCacheViewAndRescanSubtree()
    testSunburstLayoutGeometryAndHitTesting()
    try testCorruptCacheIsRejectedSafely()
    print("ALL TESTS PASSED")
} catch {
    fputs("FAIL: \(error)\n", stderr)
    exit(1)
}
