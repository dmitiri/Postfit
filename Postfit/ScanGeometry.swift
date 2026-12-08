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

#if os(iOS)
/// Combines per-frame measurements and decides when the size is steady enough to lock.
///
/// Each frame is measured independently, so one bad frame (a hand in view, a reflection) can't
/// leak into the next. The result is the per-axis median of the most recent frames, and it locks
/// only when those frames agree, rather than on the first frame that produced a number.
nonisolated struct MeasurementFusion {
    static let requiredFrames = 5
    static let windowSize = 7

    private(set) var samples: [FrameMeasurement] = []

    mutating func add(_ sample: FrameMeasurement) {
        samples.append(sample)
        if samples.count > Self.windowSize { samples.removeFirst(samples.count - Self.windowSize) }
    }

    /// The most recent frames that a decision is based on.
    private var recent: ArraySlice<FrameMeasurement> { samples.suffix(Self.requiredFrames) }

    /// Steady when every axis of the recent frames sits within about a centimetre, or 4% on big items.
    var isSteady: Bool {
        guard recent.count >= Self.requiredFrames else { return false }
        return DimensionAxis.allCases.allSatisfy { axis in
            let values = recent.map { $0.footprint.dimensions[axis] }
            guard let low = values.min(), let high = values.max(), let middle = Statistics.median(values) else { return false }
            return high - low <= max(0.8, middle * 0.04)
        }
    }

    var progress: Double {
        guard !samples.isEmpty else { return 0 }
        let counted = Double(min(samples.count, Self.requiredFrames)) / Double(Self.requiredFrames)
        return isSteady ? 1 : min(0.9, counted)
    }

    /// Median size of the recent frames, posed like the frame closest to that median.
    var estimate: FrameMeasurement? {
        guard !samples.isEmpty else { return nil }
        let window = Array(recent)
        let median = ScanDimensions(
            length: Statistics.median(window.map(\.footprint.dimensions.length)) ?? 0,
            width: Statistics.median(window.map(\.footprint.dimensions.width)) ?? 0,
            height: Statistics.median(window.map(\.footprint.dimensions.height)) ?? 0)
        func distance(_ sample: FrameMeasurement) -> Double {
            DimensionAxis.allCases.reduce(0) { $0 + abs(sample.footprint.dimensions[$1] - median[$1]) }
        }
        guard let closest = window.min(by: { distance($0) < distance($1) }) else { return nil }
        let pose = closest.footprint
        let footprint = ItemFootprint(dimensions: median, center: pose.center,
                                      lengthDirection: pose.lengthDirection, widthDirection: pose.widthDirection,
                                      upDirection: pose.upDirection, corners: pose.corners, pointCount: pose.pointCount)
        return FrameMeasurement(footprint: footprint, surfaceY: closest.surfaceY, anchor: closest.anchor,
                                outline: closest.outline, flat: window.filter(\.flat).count * 2 > window.count)
    }
}
#endif
