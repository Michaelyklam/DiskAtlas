import Foundation

// MARK: - Constants

public enum DiskAtlasConstants {
    public static let dataRoot = "/System/Volumes/Data"
    public static let cacheDir = NSHomeDirectory() + "/.cache/diskatlas"
    public static let keepFileBytes: UInt64 = 128 * 1024
    public static let cacheMagic: UInt32 = 0x4441_5331 // "DAS1"
    public static let defaultMinRelativeSize: Double = 1.0 / 180.0
    public static let defaultMaxDepth: Int = 10
}

// MARK: - Node Flags & Kind

public struct NodeFlags: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let dir        = NodeFlags(rawValue: 1 << 0)
    public static let package    = NodeFlags(rawValue: 1 << 1)
    public static let small      = NodeFlags(rawValue: 1 << 2)
    public static let restricted = NodeFlags(rawValue: 1 << 3)
    public static let mount      = NodeFlags(rawValue: 1 << 4)
    public static let cloud      = NodeFlags(rawValue: 1 << 5)
}

public enum NodeKind: String, Codable, Sendable, Hashable {
    case dir
    case package
    case file
    case small
    case smaller
    case restricted
    case mount
    case hidden
    case otherVolumes
    case free

    public var isContainer: Bool {
        self == .dir || self == .package
    }

    public var isSpecial: Bool {
        switch self {
        case .dir, .package, .file:
            return false
        case .small, .smaller, .restricted, .mount, .hidden, .otherVolumes, .free:
            return true
        }
    }

    public static func from(flags: NodeFlags) -> NodeKind {
        if flags.contains(.small) { return .small }
        if flags.contains(.mount) { return .mount }
        if flags.contains(.restricted) { return .restricted }
        if flags.contains(.package) { return .package }
        if flags.contains(.dir) { return .dir }
        return .file
    }
}

// MARK: - Snapshot Metadata & View Models

public struct CacheHeader: Codable, Sendable, Equatable {
    public var version: Int
    public var root: String
    public var scannedAt: String
    public var seconds: Double
    public var items: UInt64
    public var totalBytes: UInt64
    public var nodeCount: Int
    public var restricted: Int
    public var quick: Bool
    public var keepFileBytes: UInt64

    public init(
        version: Int = 1,
        root: String,
        scannedAt: String,
        seconds: Double,
        items: UInt64,
        totalBytes: UInt64,
        nodeCount: Int,
        restricted: Int,
        quick: Bool,
        keepFileBytes: UInt64 = DiskAtlasConstants.keepFileBytes
    ) {
        self.version = version
        self.root = root
        self.scannedAt = scannedAt
        self.seconds = seconds
        self.items = items
        self.totalBytes = totalBytes
        self.nodeCount = nodeCount
        self.restricted = restricted
        self.quick = quick
        self.keepFileBytes = keepFileBytes
    }
}

public struct ViewNode: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let size: UInt64
    public let kind: NodeKind
    public let itemCount: Int
    public let fileCount: Int
    public let isCloudOnly: Bool
    public let children: [ViewNode]

    public init(
        id: String,
        name: String,
        path: String,
        size: UInt64,
        kind: NodeKind,
        itemCount: Int = 0,
        fileCount: Int = 0,
        isCloudOnly: Bool = false,
        children: [ViewNode] = []
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.size = size
        self.kind = kind
        self.itemCount = itemCount
        self.fileCount = fileCount
        self.isCloudOnly = isCloudOnly
        self.children = children
    }
}

public struct ViewResult: Sendable, Equatable {
    public let path: String
    public let root: String
    public let scannedAt: String
    public let ageSeconds: Int
    public let minBytes: UInt64
    public let nodeCount: Int
    public let tree: ViewNode

    public init(
        path: String,
        root: String,
        scannedAt: String,
        ageSeconds: Int,
        minBytes: UInt64,
        nodeCount: Int,
        tree: ViewNode
    ) {
        self.path = path
        self.root = root
        self.scannedAt = scannedAt
        self.ageSeconds = ageSeconds
        self.minBytes = minBytes
        self.nodeCount = nodeCount
        self.tree = tree
    }
}

public struct ChildEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let size: UInt64
    public let kind: NodeKind
    public let itemCount: Int
    public let fileCount: Int
    public let isCloudOnly: Bool

    public init(
        id: String,
        name: String,
        path: String,
        size: UInt64,
        kind: NodeKind,
        itemCount: Int = 0,
        fileCount: Int = 0,
        isCloudOnly: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.size = size
        self.kind = kind
        self.itemCount = itemCount
        self.fileCount = fileCount
        self.isCloudOnly = isCloudOnly
    }
}

public struct ScanProgress: Sendable, Equatable {
    public enum State: String, Sendable, Equatable, Codable {
        case idle
        case scanning
        case finalizing
        case done
        case cancelled
        case error
    }

    public var state: State
    public var root: String
    public var displayRoot: String
    public var items: UInt64
    public var bytes: UInt64
    public var seconds: Double
    public var reusedFolders: Int
    public var quick: Bool
    public var error: String?

    public init(
        state: State = .idle,
        root: String = "",
        displayRoot: String = "",
        items: UInt64 = 0,
        bytes: UInt64 = 0,
        seconds: Double = 0,
        reusedFolders: Int = 0,
        quick: Bool = false,
        error: String? = nil
    ) {
        self.state = state
        self.root = root
        self.displayRoot = displayRoot
        self.items = items
        self.bytes = bytes
        self.seconds = seconds
        self.reusedFolders = reusedFolders
        self.quick = quick
        self.error = error
    }
}

// MARK: - Volume & Storage Models

public struct VolumeInfo: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let mountPath: String
    public let scanPath: String
    public let displayPath: String
    public let totalBytes: UInt64
    public let freeBytes: UInt64
    public let purgeableBytes: UInt64
    public let isEjectable: Bool
    public let isInternal: Bool
    public let isLocal: Bool
    public let scannedAt: String?

    public var usedBytes: UInt64 {
        totalBytes >= freeBytes ? totalBytes - freeBytes : 0
    }

    public var freePlusPurgeableBytes: UInt64 {
        min(totalBytes, freeBytes &+ purgeableBytes)
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0.0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public init(
        id: String? = nil,
        name: String,
        mountPath: String,
        scanPath: String,
        displayPath: String,
        totalBytes: UInt64,
        freeBytes: UInt64,
        purgeableBytes: UInt64,
        isEjectable: Bool,
        isInternal: Bool,
        isLocal: Bool,
        scannedAt: String? = nil
    ) {
        self.id = id ?? scanPath
        self.name = name
        self.mountPath = mountPath
        self.scanPath = scanPath
        self.displayPath = displayPath
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.purgeableBytes = purgeableBytes
        self.isEjectable = isEjectable
        self.isInternal = isInternal
        self.isLocal = isLocal
        self.scannedAt = scannedAt
    }
}

public struct CachedFolderInfo: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { root }
    public let root: String
    public let displayPath: String
    public let size: UInt64
    public let scannedAt: String

    public init(root: String, displayPath: String, size: UInt64, scannedAt: String) {
        self.root = root
        self.displayPath = displayPath
        self.size = size
        self.scannedAt = scannedAt
    }
}

public struct APFSVolumeEntry: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { device.isEmpty ? name : device }
    public let name: String
    public let roles: [String]
    public let device: String
    public let size: UInt64

    public init(name: String, roles: [String], device: String, size: UInt64) {
        self.name = name
        self.roles = roles
        self.device = device
        self.size = size
    }
}

public struct VolumeSummary: Sendable, Equatable {
    public let path: String
    public let mount: String
    public let device: String
    public let total: UInt64
    public let used: UInt64
    public let free: UInt64
    public let purgeable: UInt64
    public let freePlusPurgeable: UInt64
    public let otherVolumes: [APFSVolumeEntry]
    public let otherVolumesBytes: UInt64
    public let volumeUsed: UInt64
    public let snapshots: [String]
    public let scanned: UInt64?
    public let scanRoot: String?
    public let hidden: UInt64?
    public let restrictedFolders: Int?
    public let scannedAt: String?

    public init(
        path: String,
        mount: String,
        device: String,
        total: UInt64,
        used: UInt64,
        free: UInt64,
        purgeable: UInt64,
        freePlusPurgeable: UInt64,
        otherVolumes: [APFSVolumeEntry],
        otherVolumesBytes: UInt64,
        volumeUsed: UInt64,
        snapshots: [String],
        scanned: UInt64? = nil,
        scanRoot: String? = nil,
        hidden: UInt64? = nil,
        restrictedFolders: Int? = nil,
        scannedAt: String? = nil
    ) {
        self.path = path
        self.mount = mount
        self.device = device
        self.total = total
        self.used = used
        self.free = free
        self.purgeable = purgeable
        self.freePlusPurgeable = freePlusPurgeable
        self.otherVolumes = otherVolumes
        self.otherVolumesBytes = otherVolumesBytes
        self.volumeUsed = volumeUsed
        self.snapshots = snapshots
        self.scanned = scanned
        self.scanRoot = scanRoot
        self.hidden = hidden
        self.restrictedFolders = restrictedFolders
        self.scannedAt = scannedAt
    }
}

public struct TopItem: Sendable, Equatable, Hashable {
    public let path: String
    public let size: UInt64
    public let kind: NodeKind

    public init(path: String, size: UInt64, kind: NodeKind) {
        self.path = path
        self.size = size
        self.kind = kind
    }
}

public struct TopReport: Sendable, Equatable {
    public let path: String
    public let size: UInt64
    public let files: UInt64
    public let scannedAt: String
    public let ageSeconds: Int
    public let children: [TopItem]
    public let largestFiles: [TopItem]
    public let folderHotspots: [TopItem]

    public init(
        path: String,
        size: UInt64,
        files: UInt64,
        scannedAt: String,
        ageSeconds: Int,
        children: [TopItem],
        largestFiles: [TopItem],
        folderHotspots: [TopItem]
    ) {
        self.path = path
        self.size = size
        self.files = files
        self.scannedAt = scannedAt
        self.ageSeconds = ageSeconds
        self.children = children
        self.largestFiles = largestFiles
        self.folderHotspots = folderHotspots
    }
}

// MARK: - Errors

public enum DiskCacheError: Error, LocalizedError, Sendable, Equatable {
    case notADirectory(String)
    case unreadableRoot(String)
    case scanCancelled
    case pathNotFoundInCache(String)
    case ioFailure(String)
    case invalidCache(String)

    public var errorDescription: String? {
        switch self {
        case .notADirectory(let p):
            return "Path is not a directory: \(p)"
        case .unreadableRoot(let p):
            return "Cannot open directory for scanning: \(p)"
        case .scanCancelled:
            return "Scan was cancelled"
        case .pathNotFoundInCache(let p):
            return "Path not found in snapshot cache: \(p)"
        case .ioFailure(let msg):
            return "Snapshot I/O error: \(msg)"
        case .invalidCache(let msg):
            return "Invalid snapshot cache: \(msg)"
        }
    }
}

// MARK: - Formatting Utilities

public enum DiskFormat {
    private static let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]

    public static func humanBytes(_ bytes: UInt64) -> String {
        if bytes < 1000 {
            return "\(bytes) B"
        }
        var value = Double(bytes)
        var unitIdx = 0
        while value >= 999.5 && unitIdx < units.count - 1 {
            value /= 1000.0
            unitIdx += 1
        }
        if value >= 100.0 {
            return String(format: "%.0f %@", value, units[unitIdx])
        } else if value >= 10.0 {
            return String(format: "%.1f %@", value, units[unitIdx])
        } else {
            return String(format: "%.2f %@", value, units[unitIdx])
        }
    }

    public static func countString(_ count: UInt64) -> String {
        let digits = String(count)
        let len = digits.count
        if len <= 3 { return digits }
        var out = ""
        out.reserveCapacity(len + (len - 1) / 3)
        var rem = len % 3
        if rem == 0 { rem = 3 }
        var i = 0
        for ch in digits {
            if i == rem {
                out.append(",")
                rem += 3
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    public static func duration(_ seconds: Double) -> String {
        let clamped = max(0.0, seconds)
        if clamped < 60.0 {
            return String(format: "%.1fs", clamped)
        }
        let totalSecs = Int(clamped.rounded())
        let mins = totalSecs / 60
        let secs = totalSecs % 60
        if mins < 60 {
            return "\(mins)m \(secs)s"
        }
        let hrs = mins / 60
        let remMins = mins % 60
        return "\(hrs)h \(remMins)m"
    }

    public static func iso8601Now() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }

    public static func parseISO8601(_ iso: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: iso) {
            return d
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso)
    }

    public static func ageSeconds(from iso: String) -> Int {
        guard let date = parseISO8601(iso) else { return 0 }
        return max(0, Int(Date().timeIntervalSince(date)))
    }

    public static func relativeAge(from iso: String) -> String {
        let secs = ageSeconds(from: iso)
        if secs < 45 { return "just now" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m ago" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h ago" }
        let days = hrs / 24
        if days < 14 { return "\(days)d ago" }
        let weeks = days / 7
        return "\(weeks)w ago"
    }
}

// MARK: - Color Model

public struct AtlasColor: Sendable, Equatable, Hashable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(1.0, max(0.0, r))
        self.g = min(1.0, max(0.0, g))
        self.b = min(1.0, max(0.0, b))
        self.a = min(1.0, max(0.0, a))
    }

    public static func hsv(h: Double, s: Double, v: Double, a: Double = 1.0) -> AtlasColor {
        let hh = ((h.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
        let ss = min(1.0, max(0.0, s))
        let vv = min(1.0, max(0.0, v))

        let c = vv * ss
        let sector = hh * 6.0
        let x = c * (1.0 - abs(sector.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = vv - c

        let (r1, g1, b1): (Double, Double, Double)
        switch Int(floor(sector)) % 6 {
        case 0: (r1, g1, b1) = (c, x, 0)
        case 1: (r1, g1, b1) = (x, c, 0)
        case 2: (r1, g1, b1) = (0, c, x)
        case 3: (r1, g1, b1) = (0, x, c)
        case 4: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return AtlasColor(r: r1 + m, g: g1 + m, b: b1 + m, a: a)
    }

    public static func hsl(h: Double, s: Double, l: Double, a: Double = 1.0) -> AtlasColor {
        let hh = ((h.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0)
        let ss = min(1.0, max(0.0, s))
        let ll = min(1.0, max(0.0, l))

        if ss == 0.0 {
            return AtlasColor(r: ll, g: ll, b: ll, a: a)
        }

        let q = ll < 0.5 ? ll * (1.0 + ss) : ll + ss - ll * ss
        let p = 2.0 * ll - q

        func channel(_ tRaw: Double) -> Double {
            var t = tRaw
            if t < 0.0 { t += 1.0 }
            if t > 1.0 { t -= 1.0 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }

        return AtlasColor(
            r: channel(hh + 1.0 / 3.0),
            g: channel(hh),
            b: channel(hh - 1.0 / 3.0),
            a: a
        )
    }

    /// Smooth semantic macOS storage indicator ramp:
    /// vibrant emerald/teal below 65%, smoothly blending to warm amber (65-85%),
    /// and to coral red above 85%.
    public static func usageGauge(fraction: Double) -> AtlasColor {
        let f = min(1.0, max(0.0, fraction))

        func smoothstep(_ t: Double) -> Double {
            let c = min(1.0, max(0.0, t))
            return c * c * (3.0 - 2.0 * c)
        }

        func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
            a + (b - a) * t
        }

        if f <= 0.65 {
            let t = smoothstep(f / 0.65)
            return .hsl(
                h: lerp(0.475, 0.415, t),
                s: lerp(0.70, 0.75, t),
                l: lerp(0.46, 0.48, t)
            )
        } else if f <= 0.85 {
            let t = smoothstep((f - 0.65) / 0.20)
            return .hsl(
                h: lerp(0.415, 0.100, t),
                s: lerp(0.75, 0.88, t),
                l: lerp(0.48, 0.54, t)
            )
        } else {
            let t = smoothstep((f - 0.85) / 0.15)
            return .hsl(
                h: lerp(0.100, 0.015, t),
                s: lerp(0.88, 0.85, t),
                l: lerp(0.54, 0.56, t)
            )
        }
    }
}
