import Foundation

// MARK: - Sunburst Segment

public struct SunburstSegment: Identifiable, Sendable, Equatable {
    public let id: String
    public let node: ViewNode
    public let depth: Int
    public let startAngle: Double
    public let endAngle: Double
    public let innerRadius: Double
    public let outerRadius: Double
    public let color: AtlasColor
    public let shareOfCenter: Double

    public var midAngle: Double {
        (startAngle + endAngle) * 0.5
    }

    public init(
        id: String,
        node: ViewNode,
        depth: Int,
        startAngle: Double,
        endAngle: Double,
        innerRadius: Double,
        outerRadius: Double,
        color: AtlasColor,
        shareOfCenter: Double
    ) {
        self.id = id
        self.node = node
        self.depth = depth
        self.startAngle = startAngle
        self.endAngle = endAngle
        self.innerRadius = innerRadius
        self.outerRadius = outerRadius
        self.color = color
        self.shareOfCenter = shareOfCenter
    }
}

// MARK: - Sunburst Layout

public struct SunburstLayout: Sendable {
    public enum HitResult: Equatable, Sendable {
        case center
        case segment(SunburstSegment)
        case outside
    }

    public static let centerRadius: Double = 52.0
    public static let maxOuterRadius: Double = 260.0
    public static let maxRings: Int = 10
    public static let ringGap: Double = 2.5
    public static let taperRatio: Double = 0.85
    public static let startAngleBase: Double = -Double.pi / 2.0 // 12 o'clock, sweeping clockwise

    /// Precomputed 10-ring smooth geometric taper radii separated by `ringGap`,
    /// normalized so ring 10 outer edge lands exactly at `maxOuterRadius`.
    public static let ringBounds: [(inner: Double, outer: Double)] = {
        let totalGaps = Double(maxRings - 1) * ringGap
        let usableSpan = maxOuterRadius - centerRadius - totalGaps
        var weightSum = 0.0
        for d in 0..<maxRings {
            weightSum += pow(taperRatio, Double(d))
        }
        let w1 = usableSpan / weightSum

        var bands: [(inner: Double, outer: Double)] = []
        bands.reserveCapacity(maxRings)
        var cursor = centerRadius
        for d in 0..<maxRings {
            let inner = (d == 0) ? centerRadius : (cursor + ringGap)
            let width = w1 * pow(taperRatio, Double(d))
            let outer = (d == maxRings - 1) ? maxOuterRadius : (inner + width)
            bands.append((inner: inner, outer: outer))
            cursor = outer
        }
        return bands
    }()

    /// Curated 8-color perceptual Jewel-Tone categorical palette (HSL):
    /// Emerald, Teal, Cerulean, Indigo, Violet, Rose, Coral, Amber.
    private static let jewelPaletteHSL: [(h: Double, s: Double, l: Double)] = [
        (h: 0.435, s: 0.68, l: 0.46), // Emerald
        (h: 0.505, s: 0.70, l: 0.46), // Teal
        (h: 0.575, s: 0.76, l: 0.52), // Cerulean
        (h: 0.655, s: 0.68, l: 0.56), // Indigo
        (h: 0.755, s: 0.64, l: 0.56), // Violet
        (h: 0.925, s: 0.72, l: 0.56), // Rose
        (h: 0.030, s: 0.80, l: 0.57), // Coral
        (h: 0.105, s: 0.82, l: 0.54), // Amber
    ]

    public let totalBytes: UInt64
    public let segments: [SunburstSegment]
    public let segmentByID: [String: SunburstSegment]
    public let topLevelNodes: [ViewNode]
    public let topLevelColors: [String: AtlasColor]
    /// Outer corners of each segment that sit on the sunburst's outer silhouette.
    /// Segments with no entry have no exposed corners.
    public let exposedCorners: [String: OuterCorners]

    private let segmentsByRing: [[SunburstSegment]]

    public init(
        tree: ViewNode,
        extraTopLevelNodes: [ViewNode] = [],
        minRelativeSize: Double = DiskAtlasConstants.defaultMinRelativeSize
    ) {
        let regularChildren = tree.children
        let childrenSum = regularChildren.reduce(UInt64(0)) { $0 &+ $1.size }
        let baseTotal = max(tree.size, childrenSum)
        let extrasSum = extraTopLevelNodes.reduce(UInt64(0)) { $0 &+ $1.size }
        let grandTotal = baseTotal &+ extrasSum

        self.totalBytes = grandTotal
        let combinedTop = regularChildren + extraTopLevelNodes
        self.topLevelNodes = combinedTop

        guard grandTotal > 0 else {
            self.segments = []
            self.segmentByID = [:]
            self.topLevelColors = [:]
            self.exposedCorners = [:]
            self.segmentsByRing = Array(repeating: [], count: Self.maxRings)
            return
        }

        let twoPi = Double.pi * 2.0
        let totalDouble = Double(grandTotal)
        var allSegments: [SunburstSegment] = []
        var byID: [String: SunburstSegment] = [:]
        var topColors: [String: AtlasColor] = [:]
        var ringBuckets: [[SunburstSegment]] = Array(repeating: [], count: Self.maxRings)

        func specialColor(for kind: NodeKind) -> AtlasColor? {
            switch kind {
            case .smaller:
                return AtlasColor(r: 0.36, g: 0.39, b: 0.45)
            case .small:
                return AtlasColor(r: 0.42, g: 0.46, b: 0.53)
            case .hidden:
                return AtlasColor(r: 0.56, g: 0.35, b: 0.63)
            case .otherVolumes:
                return AtlasColor(r: 0.41, g: 0.44, b: 0.68)
            case .free:
                return AtlasColor(r: 0.30, g: 0.32, b: 0.36)
            case .restricted:
                return AtlasColor(r: 0.78, g: 0.48, b: 0.24)
            case .mount:
                return AtlasColor(r: 0.34, g: 0.54, b: 0.58)
            case .dir, .package, .file:
                return nil
            }
        }

        func colorForNode(
            kind: NodeKind,
            baseHSL: (h: Double, s: Double, l: Double),
            depth: Int,
            siblingIndex: Int,
            siblingCount: Int
        ) -> (color: AtlasColor, nextHSL: (h: Double, s: Double, l: Double)) {
            if let fixed = specialColor(for: kind) {
                return (fixed, baseHSL)
            }

            let depthStep = Double(max(0, depth - 1))
            let denom = Double(max(1, siblingCount - 1))
            let centered = siblingCount > 1 ? (Double(siblingIndex) / denom - 0.5) : 0.0
            let hueShift = (depth == 1) ? 0.0 : centered * 0.045

            let h = baseHSL.h + hueShift
            let depthLightnessBoost = min(0.24, depthStep * 0.028)
            let depthSatDrop = min(0.24, depthStep * 0.026)

            var s = max(0.38, baseHSL.s - depthSatDrop)
            var l = min(0.75, baseHSL.l + depthLightnessBoost)

            if kind == .file {
                s = max(0.26, s * 0.78)
                l = min(0.78, l + 0.05)
            }

            return (AtlasColor.hsl(h: h, s: s, l: l), (h: h, s: baseHSL.s, l: baseHSL.l))
        }

        func layoutChildren(
            nodes: [ViewNode],
            parentSize: UInt64,
            startAngle: Double,
            availableSweep: Double,
            depth: Int,
            parentHSL: (h: Double, s: Double, l: Double)?
        ) {
            guard depth <= Self.maxRings, !nodes.isEmpty, availableSweep > 0 else { return }
            let band = Self.ringBounds[depth - 1]
            let sumChildren = nodes.reduce(UInt64(0)) { $0 &+ $1.size }
            let scaleDenom = Double(max(parentSize, sumChildren))
            guard scaleDenom > 0 else { return }

            var angleCursor = startAngle
            var categoricalRank = 0
            let count = nodes.count

            for (idx, child) in nodes.enumerated() {
                let assignedBase: (h: Double, s: Double, l: Double)
                if let pHSL = parentHSL {
                    assignedBase = pHSL
                } else if specialColor(for: child.kind) != nil {
                    assignedBase = Self.jewelPaletteHSL[0]
                } else {
                    assignedBase = Self.jewelPaletteHSL[categoricalRank % Self.jewelPaletteHSL.count]
                    categoricalRank += 1
                }

                let (segColor, childHSL) = colorForNode(
                    kind: child.kind,
                    baseHSL: assignedBase,
                    depth: depth,
                    siblingIndex: idx,
                    siblingCount: count
                )

                if depth == 1 {
                    topColors[child.id] = segColor
                }

                guard child.size > 0 else { continue }
                let share = Double(child.size) / totalDouble
                let sweep = availableSweep * (Double(child.size) / scaleDenom)
                let segStart = angleCursor
                let segEnd = min(startAngle + availableSweep, segStart + sweep)
                angleCursor = segEnd

                guard share >= minRelativeSize, segEnd > segStart else { continue }

                let seg = SunburstSegment(
                    id: child.id,
                    node: child,
                    depth: depth,
                    startAngle: segStart,
                    endAngle: segEnd,
                    innerRadius: band.inner,
                    outerRadius: band.outer,
                    color: segColor,
                    shareOfCenter: share
                )
                allSegments.append(seg)
                byID[seg.id] = seg
                ringBuckets[depth - 1].append(seg)

                if !child.children.isEmpty && depth < Self.maxRings {
                    layoutChildren(
                        nodes: child.children,
                        parentSize: child.size,
                        startAngle: segStart,
                        availableSweep: segEnd - segStart,
                        depth: depth + 1,
                        parentHSL: childHSL
                    )
                }
            }
        }

        layoutChildren(
            nodes: combinedTop,
            parentSize: grandTotal,
            startAngle: Self.startAngleBase,
            availableSweep: twoPi,
            depth: 1,
            parentHSL: nil
        )

        self.segments = allSegments
        self.segmentByID = byID
        self.topLevelColors = topColors
        self.segmentsByRing = ringBuckets
        self.exposedCorners = Self.computeExposedCorners(rings: ringBuckets)
    }

    // MARK: - Silhouette Corners

    public struct OuterCorners: OptionSet, Sendable, Hashable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        /// Corner where the outer arc meets the start (counter-clockwise) radial edge.
        public static let start = OuterCorners(rawValue: 1 << 0)
        /// Corner where the outer arc meets the end (clockwise) radial edge.
        public static let end = OuterCorners(rawValue: 1 << 1)
    }

    /// An outer corner is exposed when no segment in the same ring continues past that
    /// radial edge and no segment in the next ring continues outward from just inside it.
    /// Neighbors within a small arc-length tolerance count as touching so the hairline
    /// gaps left by filtered-out tiny siblings don't read as edges.
    private static func computeExposedCorners(rings: [[SunburstSegment]]) -> [String: OuterCorners] {
        var result: [String: OuterCorners] = [:]
        for (ringIdx, ring) in rings.enumerated() {
            let next: [SunburstSegment] = ringIdx + 1 < rings.count ? rings[ringIdx + 1] : []
            let tolerance = 2.0 / ringBounds[ringIdx].outer
            for seg in ring {
                let sweep = seg.endAngle - seg.startAngle
                guard sweep < Double.pi * 2.0 - 0.0005 else { continue }
                let inset = min(tolerance, sweep * 0.5)
                var corners: OuterCorners = []
                if !anySegment(in: ring, overlaps: seg.startAngle - tolerance, seg.startAngle, excluding: seg.id)
                    && !anySegment(in: next, overlaps: seg.startAngle, seg.startAngle + inset, excluding: nil) {
                    corners.insert(.start)
                }
                if !anySegment(in: ring, overlaps: seg.endAngle, seg.endAngle + tolerance, excluding: seg.id)
                    && !anySegment(in: next, overlaps: seg.endAngle - inset, seg.endAngle, excluding: nil) {
                    corners.insert(.end)
                }
                if !corners.isEmpty {
                    result[seg.id] = corners
                }
            }
        }
        return result
    }

    /// Whether any segment of an angle-sorted ring overlaps the open interval (lo, hi),
    /// treating angles as wrapping around the full circle.
    private static func anySegment(
        in ring: [SunburstSegment],
        overlaps lo: Double,
        _ hi: Double,
        excluding excludedID: String?
    ) -> Bool {
        guard !ring.isEmpty, hi > lo else { return false }
        let twoPi = Double.pi * 2.0
        let base = startAngleBase
        var a = lo
        while a < base { a += twoPi }
        while a >= base + twoPi { a -= twoPi }
        let b = a + (hi - lo)
        if b > base + twoPi {
            return overlapsSorted(ring, a, base + twoPi, excludedID)
                || overlapsSorted(ring, base, b - twoPi, excludedID)
        }
        return overlapsSorted(ring, a, b, excludedID)
    }

    private static func overlapsSorted(
        _ ring: [SunburstSegment],
        _ lo: Double,
        _ hi: Double,
        _ excludedID: String?
    ) -> Bool {
        // First segment whose end lies beyond `lo`.
        var low = 0
        var high = ring.count
        while low < high {
            let mid = (low + high) >> 1
            if ring[mid].endAngle <= lo { low = mid + 1 } else { high = mid }
        }
        var i = low
        while i < ring.count && ring[i].startAngle < hi {
            if ring[i].id != excludedID { return true }
            i += 1
        }
        return false
    }

    // MARK: - O(log N) Polar Hit Testing

    public func hitTest(dx: Double, dy: Double, scale: Double) -> HitResult {
        guard scale > 0 else { return .outside }
        let r = hypot(dx, dy) / scale
        if r < Self.centerRadius {
            return .center
        }
        if r > Self.maxOuterRadius {
            return .outside
        }

        // Binary search tapered ring bounds; radii falling inside gap channels return .outside.
        var lo = 0
        var hi = Self.ringBounds.count - 1
        var matchedRing: Int?
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let band = Self.ringBounds[mid]
            if r < band.inner {
                hi = mid - 1
            } else if r > band.outer {
                lo = mid + 1
            } else {
                matchedRing = mid
                break
            }
        }
        guard let ringIdx = matchedRing else { return .outside }

        // Normalize polar angle into [startAngleBase, startAngleBase + 2*pi).
        let twoPi = Double.pi * 2.0
        var angle = atan2(dy, dx)
        while angle < Self.startAngleBase {
            angle += twoPi
        }
        while angle >= Self.startAngleBase + twoPi {
            angle -= twoPi
        }

        let ring = segmentsByRing[ringIdx]
        var sLo = 0
        var sHi = ring.count - 1
        while sLo <= sHi {
            let mid = (sLo + sHi) >> 1
            let seg = ring[mid]
            if angle < seg.startAngle {
                sHi = mid - 1
            } else if angle > seg.endAngle {
                sLo = mid + 1
            } else {
                return .segment(seg)
            }
        }
        return .outside
    }
}
