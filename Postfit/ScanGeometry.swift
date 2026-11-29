import CoreGraphics
import Foundation
import simd

/// A measured item's footprint and height, in world space and in centimetres.
nonisolated public struct ItemFootprint: Hashable, Sendable {
    /// Length is always the longer side of the footprint.
    public let dimensions: ScanDimensions
    /// Centre of the footprint, on the surface.
    public let center: SIMD3<Float>
    /// Unit world directions on the surface along the item's length and width.
    public let lengthDirection: SIMD3<Float>
    public let widthDirection: SIMD3<Float>
    public let upDirection: SIMD3<Float>
    /// The four footprint corners on the surface.
    public let corners: [SIMD3<Float>]
    public let pointCount: Int
    public var surfacePoints: [SIMD3<Float>] = []
}

nonisolated public enum ItemMeasurementOutcome: Hashable, Sendable {
    case measured(ItemFootprint)
    /// Nothing stands above the surface near the reticle.
    case noItemNearReticle
    /// Something is there, but too few depth points describe it.
    case insufficientPoints(count: Int)
}

/// Turns world-space depth points into item dimensions. Contains no ARKit types so it runs anywhere.
nonisolated public struct ItemMeasurer: Sendable {
    public var planeTolerance: Float
    public var seedSearchRadius: Float
    public var minimumClusterPointCount: Int
    public var heightPercentile: Double
    public var clusterer: PointClusterer

    public init(
        planeTolerance: Float = MeasurementPolicy.planeToleranceM,
        seedSearchRadius: Float = MeasurementPolicy.seedSearchRadiusM,
        minimumClusterPointCount: Int = MeasurementPolicy.minimumClusterPointCount,
        heightPercentile: Double = MeasurementPolicy.heightPercentile,
        clusterer: PointClusterer = PointClusterer()
    ) {
        self.planeTolerance = planeTolerance
        self.seedSearchRadius = seedSearchRadius
        self.minimumClusterPointCount = minimumClusterPointCount
        self.heightPercentile = heightPercentile
        self.clusterer = clusterer
    }

    /// Measures the item under `seed`, a point on the surface where the reticle lands.
    public func measure(points: [SIMD3<Float>], on plane: SurfacePlane, near seed: SIMD3<Float>, isolatedObject: Bool = false) -> ItemMeasurementOutcome {
        let raised = points.filter { plane.height(of: $0) > planeTolerance }
        guard !raised.isEmpty else { return .noItemNearReticle }

        let seedFlat = plane.flatten(seed)
        let clusters = isolatedObject ? [Array(raised.indices)] : clusterer.clusters(of: raised)
        let candidates = clusters.compactMap { members -> (members: [Int], distance: Float)? in
            // Ignore tiny fragments before selecting the object, rather than allowing
            // a small nearby patch to win and hide a valid cluster behind it.
            guard members.count >= minimumClusterPointCount else { return nil }
            let distance = members.reduce(Float.greatestFiniteMagnitude) { nearest, index in
                min(nearest, simd_distance(plane.flatten(raised[index]), seedFlat))
            }
            return isolatedObject || distance <= seedSearchRadius ? (members, distance) : nil
        }
        // Prefer a footprint containing the aim point. Thin objects may have depth
        // only along their edges, so nearest-point distance alone selects fragments.
        func containsSeed(_ members: [Int]) -> Bool {
            guard let rectangle = OrientedRectangle.minimumArea(enclosing: members.map { plane.flatten(raised[$0]) }) else { return false }
            let offset = seedFlat - rectangle.center
            return abs(simd_dot(offset, rectangle.lengthAxis)) <= rectangle.length / 2
                && abs(simd_dot(offset, rectangle.widthAxis)) <= rectangle.width / 2
        }
        guard let chosen = candidates.min(by: { lhs, rhs in
            let leftContains = containsSeed(lhs.members), rightContains = containsSeed(rhs.members)
            if leftContains != rightContains { return leftContains }
            return lhs.distance == rhs.distance ? lhs.members.count > rhs.members.count : lhs.distance < rhs.distance
        }) else {
            return .noItemNearReticle
        }
        guard chosen.members.count >= minimumClusterPointCount else {
            return .insufficientPoints(count: chosen.members.count)
        }

        let clusterPoints = chosen.members.map { raised[$0] }
        let flatPoints = clusterPoints.map(plane.flatten)
        guard let rectangle = OrientedRectangle.minimumArea(enclosing: flatPoints),
              let heightM = Statistics.percentile(clusterPoints.map(plane.height(of:)), heightPercentile)
        else {
            return .insufficientPoints(count: chosen.members.count)
        }

        let toCentimetres = MeasurementPolicy.centimetresPerMetre
        let dimensions = ScanDimensions(
            length: Double(rectangle.length) * toCentimetres,
            width: Double(rectangle.width) * toCentimetres,
            height: Double(heightM) * toCentimetres
        )
        return .measured(
            ItemFootprint(
                dimensions: dimensions,
                center: plane.worldPoint(rectangle.center),
                lengthDirection: plane.worldDirection(rectangle.lengthAxis),
                widthDirection: plane.worldDirection(rectangle.widthAxis),
                upDirection: plane.normal,
                corners: rectangle.corners.map { plane.worldPoint($0) },
                pointCount: clusterPoints.count,
                surfacePoints: stride(from: 0, to: clusterPoints.count, by: max(1, clusterPoints.count / 600)).map { clusterPoints[$0] }
            )
        )
    }
}

import Foundation

/// The owned home for every tuning value in the depth measurement pipeline.
nonisolated public enum MeasurementPolicy {
    /// Points this close to the detected surface are treated as the surface, not the item.
    /// Large enough to absorb LiDAR noise on a table, small enough to keep thin items.
    public static let planeToleranceM: Float = 0.01

    /// Grid cell size used to decide which points touch. Points in neighbouring cells join one cluster.
    public static let clusterVoxelSizeM: Float = 0.02

    /// The item cluster must come within this horizontal distance of the reticle point.
    public static let seedSearchRadiusM: Float = 0.12

    /// Clusters with fewer points are treated as noise rather than an item.
    public static let minimumClusterPointCount = 40

    /// Height is read at this percentile of point heights so a few stray high points are ignored.
    public static let heightPercentile = 0.95

    /// Points further than this from the camera are too noisy to measure with.
    public static let maximumDepthM: Float = 2.5

    public static let centimetresPerMetre: Double = 100

    /// Number of recent frames combined into one smoothed measurement.
    public static let smoothingWindowFrameCount = 12

    /// The largest change across the window, on any axis, still considered steady.
    /// Real LiDAR readings wobble by about a centimetre even when the phone is still,
    /// so a tighter value never settles on a real device.
    public static let stabilityToleranceCm = 1.5

    /// Consecutive steady frames required before the measurement locks, about half a second.
    public static let requiredStableFrameCount = 10

    /// A spread above this multiple of the stability tolerance prompts people to hold steady.
    public static let unsteadySpreadMultiple = 2.0
}

/// The owned thresholds for describing measurement quality to people.
nonisolated public enum MeasurementQualityPolicy {
    public static let goodMaximumSpreadCm = 0.5
    public static let fairMaximumSpreadCm = 1.0
    public static let goodMinimumPointCount = 400
    public static let fairMinimumPointCount = 120
}

import Foundation
import simd

/// A rectangle in flat coordinates that may be rotated.
nonisolated public struct OrientedRectangle: Hashable, Sendable {
    public let center: SIMD2<Float>
    /// Unit direction of the longer side.
    public let lengthAxis: SIMD2<Float>
    public let length: Float
    public let width: Float

    public var widthAxis: SIMD2<Float> {
        SIMD2(-lengthAxis.y, lengthAxis.x)
    }

    public var area: Float {
        length * width
    }

    public var corners: [SIMD2<Float>] {
        let halfLength = lengthAxis * (length / 2)
        let halfWidth = widthAxis * (width / 2)
        return [
            center - halfLength - halfWidth,
            center + halfLength - halfWidth,
            center + halfLength + halfWidth,
            center - halfLength + halfWidth
        ]
    }

    /// The smallest-area rectangle containing every point.
    ///
    /// The optimal rectangle always has one side lying along an edge of the convex hull,
    /// so only those orientations need to be tried.
    public static func minimumArea(enclosing points: [SIMD2<Float>]) -> OrientedRectangle? {
        let hull = ConvexHull.of(points)
        guard hull.count >= 3 else { return nil }

        var best: OrientedRectangle?
        for index in hull.indices {
            let start = hull[index]
            let end = hull[(index + 1) % hull.count]
            let edge = end - start
            let edgeLength = simd_length(edge)
            guard edgeLength > .ulpOfOne else { continue }

            let axisA = edge / edgeLength
            let axisB = SIMD2(-axisA.y, axisA.x)
            var minA = Float.greatestFiniteMagnitude, maxA = -Float.greatestFiniteMagnitude
            var minB = Float.greatestFiniteMagnitude, maxB = -Float.greatestFiniteMagnitude
            for point in hull {
                let a = simd_dot(point, axisA)
                let b = simd_dot(point, axisB)
                minA = min(minA, a); maxA = max(maxA, a)
                minB = min(minB, b); maxB = max(maxB, b)
            }

            let extentA = maxA - minA
            let extentB = maxB - minB
            let area = extentA * extentB
            guard best.map({ area < $0.area }) ?? true else { continue }

            let center = axisA * ((minA + maxA) / 2) + axisB * ((minB + maxB) / 2)
            best = extentA >= extentB
                ? OrientedRectangle(center: center, lengthAxis: axisA, length: extentA, width: extentB)
                : OrientedRectangle(center: center, lengthAxis: axisB, length: extentB, width: extentA)
        }
        return best
    }
}

nonisolated enum ConvexHull {
    /// Andrew's monotone chain. Returns hull vertices counter-clockwise without repeating the first.
    static func of(_ points: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard sorted.count >= 3 else { return sorted }

        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }

        var lower: [SIMD2<Float>] = []
        for point in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 {
                lower.removeLast()
            }
            lower.append(point)
        }
        var upper: [SIMD2<Float>] = []
        for point in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 {
                upper.removeLast()
            }
            upper.append(point)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }
}

import Foundation
import simd

/// Groups points into connected clusters using a voxel grid.
///
/// Two points belong to the same cluster when a chain of occupied neighbouring cells joins them.
/// This separates the item from other objects nearby that do not touch it.
nonisolated public struct PointClusterer: Sendable {
    public let voxelSize: Float

    public init(voxelSize: Float = MeasurementPolicy.clusterVoxelSizeM) {
        self.voxelSize = voxelSize
    }

    /// Returns clusters as arrays of indices into `points`, largest first.
    public func clusters(of points: [SIMD3<Float>]) -> [[Int]] {
        var cells: [VoxelKey: [Int]] = [:]
        for (index, point) in points.enumerated() {
            cells[key(for: point), default: []].append(index)
        }

        var visited: Set<VoxelKey> = []
        var clusters: [[Int]] = []
        for start in cells.keys where !visited.contains(start) {
            var members: [Int] = []
            var queue = [start]
            visited.insert(start)
            while let cell = queue.popLast() {
                members += cells[cell] ?? []
                for neighbour in cell.neighbours where cells[neighbour] != nil && !visited.contains(neighbour) {
                    visited.insert(neighbour)
                    queue.append(neighbour)
                }
            }
            clusters.append(members.sorted())
        }
        return clusters.sorted { $0.count == $1.count ? $0[0] < $1[0] : $0.count > $1.count }
    }

    private func key(for point: SIMD3<Float>) -> VoxelKey {
        VoxelKey(
            x: Int((point.x / voxelSize).rounded(.down)),
            y: Int((point.y / voxelSize).rounded(.down)),
            z: Int((point.z / voxelSize).rounded(.down))
        )
    }
}

nonisolated struct VoxelKey: Hashable, Sendable {
    let x: Int
    let y: Int
    let z: Int

    /// The 26 cells sharing a face, edge or corner with this one.
    var neighbours: [VoxelKey] {
        var result: [VoxelKey] = []
        result.reserveCapacity(26)
        for dx in -1...1 {
            for dy in -1...1 {
                for dz in -1...1 where dx != 0 || dy != 0 || dz != 0 {
                    result.append(VoxelKey(x: x + dx, y: y + dy, z: z + dz))
                }
            }
        }
        return result
    }
}

import Foundation
import simd

/// An infinite flat surface in world space, such as the table an item sits on.
nonisolated public struct SurfacePlane: Hashable, Sendable {
    public let origin: SIMD3<Float>
    /// Unit normal pointing away from the surface, towards the item.
    public let normal: SIMD3<Float>
    /// Two unit directions lying in the plane, used for flat 2D coordinates.
    public let basisU: SIMD3<Float>
    public let basisV: SIMD3<Float>

    public init(origin: SIMD3<Float>, normal: SIMD3<Float>) {
        let unitNormal = simd_normalize(normal)
        // Any axis not parallel to the normal gives a stable in-plane direction.
        let reference: SIMD3<Float> = abs(unitNormal.x) < 0.9 ? [1, 0, 0] : [0, 1, 0]
        let u = simd_normalize(simd_cross(reference, unitNormal))
        self.origin = origin
        self.normal = unitNormal
        self.basisU = u
        self.basisV = simd_cross(unitNormal, u)
    }

    /// Signed distance above the surface. Negative values lie below it.
    public func height(of point: SIMD3<Float>) -> Float {
        simd_dot(point - origin, normal)
    }

    /// Flat coordinates of the point's shadow on the surface.
    public func flatten(_ point: SIMD3<Float>) -> SIMD2<Float> {
        let offset = point - origin
        return SIMD2(simd_dot(offset, basisU), simd_dot(offset, basisV))
    }

    /// The world position of flat coordinates lifted to the given height.
    public func worldPoint(_ flat: SIMD2<Float>, height: Float = 0) -> SIMD3<Float> {
        origin + basisU * flat.x + basisV * flat.y + normal * height
    }

    /// A world direction lying in the plane for a flat direction.
    public func worldDirection(_ flat: SIMD2<Float>) -> SIMD3<Float> {
        simd_normalize(basisU * flat.x + basisV * flat.y)
    }
}

import Foundation

/// One of the three named extents of a box-shaped volume.
nonisolated public enum DimensionAxis: String, CaseIterable, Codable, Sendable {
    case length
    case width
    case height
}

/// Three box-shaped extents, always stored in centimetres.
nonisolated public struct ScanDimensions: Codable, Hashable, Sendable {
    public var length: Double
    public var width: Double
    public var height: Double

    public init(length: Double, width: Double, height: Double) {
        self.length = length
        self.width = width
        self.height = height
    }

    public subscript(axis: DimensionAxis) -> Double {
        get {
            switch axis {
            case .length: length
            case .width: width
            case .height: height
            }
        }
        set {
            switch axis {
            case .length: length = newValue
            case .width: width = newValue
            case .height: height = newValue
            }
        }
    }

    public var volume: Double {
        length * width * height
    }

    public var isPhysicallyValid: Bool {
        DimensionAxis.allCases.allSatisfy { self[$0].isFinite && self[$0] > 0 }
    }

    /// The same extents reordered from longest to shortest.
    public var sortedDescending: ScanDimensions {
        let sorted = [length, width, height].sorted(by: >)
        return ScanDimensions(length: sorted[0], width: sorted[1], height: sorted[2])
    }

    public var longestSide: Double {
        sortedDescending.length
    }

    public var secondLongestSide: Double {
        sortedDescending.width
    }

    /// Longest side plus twice the sum of the other two, as carriers define it.
    public var lengthPlusGirth: Double {
        let sorted = sortedDescending
        return sorted.length + 2 * (sorted.width + sorted.height)
    }

    /// Grows every extent by the given clearance on both of its faces.
    public func expanded(byPerSide clearance: Double) -> ScanDimensions {
        ScanDimensions(
            length: length + 2 * clearance,
            width: width + 2 * clearance,
            height: height + 2 * clearance
        )
    }

    /// All six ways the item can be placed with its faces parallel to a container's walls.
    public var orientations: [ScanDimensions] {
        [
            ScanDimensions(length: length, width: width, height: height),
            ScanDimensions(length: length, width: height, height: width),
            ScanDimensions(length: width, width: length, height: height),
            ScanDimensions(length: width, width: height, height: length),
            ScanDimensions(length: height, width: length, height: width),
            ScanDimensions(length: height, width: width, height: length)
        ]
    }
}

import Foundation

/// How trustworthy a measurement looks, in words people can act on.
nonisolated public enum MeasurementQuality: String, Codable, Hashable, Sendable, CaseIterable {
    case good
    case fair
    case low

    public static func assess(spreadCm: Double, pointCount: Int) -> MeasurementQuality {
        if spreadCm <= MeasurementQualityPolicy.goodMaximumSpreadCm,
           pointCount >= MeasurementQualityPolicy.goodMinimumPointCount {
            return .good
        }
        if spreadCm <= MeasurementQualityPolicy.fairMaximumSpreadCm,
           pointCount >= MeasurementQualityPolicy.fairMinimumPointCount {
            return .fair
        }
        return .low
    }
}

nonisolated public struct SmoothedMeasurement: Hashable, Sendable {
    public let dimensions: ScanDimensions
    /// The largest range seen on any axis across the window.
    public let spreadCm: Double
    public let sampleCount: Int
    /// From 0 to 1, how close the measurement is to locking.
    public let stabilityProgress: Double

    public var isStable: Bool {
        stabilityProgress >= 1
    }
}

/// Combines per-frame measurements into a steady value and decides when it can lock.
///
/// A rolling median is used rather than an average because a single bad frame
/// (a hand passing through, a reflection) should not drag the result.
nonisolated public struct MeasurementSmoother: Sendable {
    public let windowSize: Int
    public let stabilityToleranceCm: Double
    public let requiredStableFrames: Int

    private var window: [ScanDimensions] = []
    private var consecutiveStableFrames = 0

    public init(
        windowSize: Int = MeasurementPolicy.smoothingWindowFrameCount,
        stabilityToleranceCm: Double = MeasurementPolicy.stabilityToleranceCm,
        requiredStableFrames: Int = MeasurementPolicy.requiredStableFrameCount
    ) {
        self.windowSize = max(windowSize, 1)
        self.stabilityToleranceCm = stabilityToleranceCm
        self.requiredStableFrames = max(requiredStableFrames, 1)
    }

    public var sampleCount: Int {
        window.count
    }

    @discardableResult
    public mutating func add(_ sample: ScanDimensions) -> SmoothedMeasurement {
        window.append(Self.normalized(sample))
        if window.count > windowSize {
            window.removeFirst(window.count - windowSize)
        }

        let spread = DimensionAxis.allCases.map { axis in
            let values = window.map { $0[axis] }
            return (values.max() ?? 0) - (values.min() ?? 0)
        }.max() ?? 0

        let windowIsFull = window.count == windowSize
        if windowIsFull && spread <= stabilityToleranceCm {
            consecutiveStableFrames += 1
        } else {
            consecutiveStableFrames = 0
        }

        let median = ScanDimensions(
            length: Statistics.median(window.map(\.length)) ?? 0,
            width: Statistics.median(window.map(\.width)) ?? 0,
            height: Statistics.median(window.map(\.height)) ?? 0
        )
        return SmoothedMeasurement(
            dimensions: median,
            spreadCm: spread,
            sampleCount: window.count,
            stabilityProgress: min(Double(consecutiveStableFrames) / Double(requiredStableFrames), 1)
        )
    }

    public mutating func reset() {
        window.removeAll()
        consecutiveStableFrames = 0
    }

    /// Footprint sides can swap between frames as the rectangle fit rotates, so length is always the longer one.
    static func normalized(_ sample: ScanDimensions) -> ScanDimensions {
        ScanDimensions(
            length: max(sample.length, sample.width),
            width: min(sample.length, sample.width),
            height: sample.height
        )
    }
}

import Foundation

nonisolated public enum Statistics {
    /// Nearest-rank percentile. `fraction` runs from 0 to 1.
    public static func percentile<Value: BinaryFloatingPoint>(_ values: [Value], _ fraction: Double) -> Value? {
        guard !values.isEmpty else { return nil }
        let clamped = min(max(fraction, 0), 1)
        let sorted = values.sorted()
        let rank = Int((clamped * Double(sorted.count)).rounded(.up))
        return sorted[max(rank, 1) - 1]
    }

    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}

// Shared normalized focal region for the camera's visible object area.
nonisolated enum ScanFocus {
    static func rect(in size: CGSize) -> CGRect {
        CGRect(x: size.width * 0.08, y: size.height * 0.18,
               width: size.width * 0.84, height: size.height * 0.54)
    }
}
