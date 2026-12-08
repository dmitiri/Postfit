#if os(iOS)
import ARKit
import Vision
import simd

/// Why a frame couldn't be measured, phrased as something the person can fix.
nonisolated enum ScanProblem: Equatable, Sendable {
    case noDepth, noSurface, noObject, cutOff, tooClose, tooFar, lookDown, tooLarge

    var message: String {
        switch self {
        case .noDepth: "Not enough depth detail. Add light and move a little closer."
        case .noSurface: "Show some of the table or floor around your item."
        case .noObject: "Aim at your item. It should sit on a table or the floor."
        case .cutOff: "Move back so the whole item and a little space around it are in view."
        case .tooClose: "Move back a little."
        case .tooFar: "Move closer. About 30–80 cm away works best."
        case .lookDown: "Raise the phone and look down at your item at an angle."
        case .tooLarge: "Aim at a single item. Postfit measures one item at a time."
        }
    }
}

/// One frame's measurement of the item under the target.
nonisolated struct FrameMeasurement: Sendable {
    let footprint: ItemFootprint
    /// Height of the support surface (world y) the item was measured against.
    let surfaceY: Float
    /// A point inside the item, used to keep following it as the camera moves.
    let anchor: SIMD3<Float>
    /// Points around the item's edge in world space, so its outline can be redrawn from any camera pose.
    let outline: [SIMD3<Float>]
    /// LiDAR saw no raised surface, so the size came from the camera outline on the table.
    let flat: Bool
}

nonisolated enum FrameAnalysis: Sendable {
    case measured(FrameMeasurement)
    case problem(ScanProblem)
}

/// Measures the item at a target point in a single ARKit frame.
///
/// The pipeline, all in the same frame so depth, camera image and pose agree:
/// 1. Lift every LiDAR pixel into world space.
/// 2. Find the support surface from the depth itself, so any LiDAR bias cancels out of the item height.
/// 3. Grow the item outward from the target across connected depth that stands above the surface.
/// 4. Use the camera's object mask to separate items that touch, and to restore edge pixels LiDAR loses.
/// 5. Fit the smallest rectangle around the footprint and read the height from the top surface.
nonisolated enum ScanFrameAnalyzer {
    static let maximumDepth: Float = 2.0
    static let minimumItemPixels = 25

    /// `target` is in normalised camera-image coordinates. `anchor`, when known, takes precedence
    /// because a world point stays on the item as the camera moves.
    static func analyze(frame: ARFrame, target: CGPoint?, anchor: SIMD3<Float>?, surfaceY knownSurface: Float?) -> FrameAnalysis {
        guard let depth = DepthGrid(frame: frame) else { return .problem(.noDepth) }
        let camera = frame.camera.transform
        let eye = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)

        // Low angles hide the far side of the item, which shrinks the footprint.
        let forward = -SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        if forward.y > -0.3 { return .problem(.lookDown) }

        let targetImage = anchor.flatMap { depth.normalizedImagePoint(of: $0) } ?? target ?? CGPoint(x: 0.5, y: 0.5)
        guard let seed = depth.nearestValidPixel(to: targetImage, radius: 4) else { return .problem(.noDepth) }

        guard let surfaceY = knownSurface.map({ depth.refinedSurface(near: seed, from: $0) ?? $0 })
                ?? depth.estimateSurface(around: seed, eyeY: eye.y) else {
            return .problem(.noSurface)
        }
        let tolerance = depth.surfaceTolerance(near: seed, surfaceY: surfaceY)

        let mask = ForegroundMask(frame: frame)
        var region = depth.growItem(from: seed, surfaceY: surfaceY, tolerance: tolerance)
        var instance: UInt8?
        if let mask {
            instance = mask.dominantInstance(in: region, depth: depth) ?? mask.instance(near: targetImage)
            // A mask far larger than the item is a mat, a desk or a cluster of things, not the item.
            if let candidate = instance, !region.isEmpty,
               mask.areaFraction(of: candidate) > 2.5 * Double(region.count) / Double(depth.width * depth.height) {
                instance = nil
            }
            if let instance, !region.isEmpty {
                // Split items that touch: keep the depth pixels the camera also sees as this object.
                let kept = region.filter { mask.contains(depth.normalizedImagePoint(ofPixel: $0), instance: instance, dilation: 2) }
                if Double(kept.count) >= Double(region.count) * 0.6 { region = kept }
            }
        }

        if region.count < minimumItemPixels {
            // Paper, envelopes and other flat items barely rise above the surface.
            if let mask, let instance,
               let flat = flatItem(mask: mask, instance: instance, depth: depth, surfaceY: surfaceY, tolerance: tolerance) {
                return flat
            }
            return .problem(.noObject)
        }
        let members = depth.membership(of: region)
        var cutOff = depth.touchesBorder(region)
        if let mask, let instance, mask.touchesBorder(instance) { cutOff = true }
        if cutOff { return .problem(.cutOff) }

        let items = region.map { depth.points[$0] }
        let centroid = items.reduce(SIMD3<Float>.zero, +) / Float(items.count)
        let distance = simd_distance(centroid, eye)
        if distance < 0.18 { return .problem(.tooClose) }
        if distance > 1.6 { return .problem(.tooFar) }

        let heights = items.map { $0.y - surfaceY }
        guard let top = Statistics.percentile(heights, 0.98), top > 0 else { return .problem(.noObject) }

        // Footprint: item depth plus reconstructed edges, on the surface plane.
        var flat = items.map { SIMD2($0.x, $0.z) }
        flat += depth.edgeExtension(of: region, members: members, surfaceY: surfaceY, maxHeight: top)
        if let mask, let instance {
            flat += mask.silhouetteEdges(instance: instance, depth: depth, members: members, surfaceY: surfaceY, maxHeight: top)
        }
        guard let rectangle = OrientedRectangle.minimumArea(enclosing: flat) else { return .problem(.noObject) }
        if rectangle.length > 1.5 { return .problem(.tooLarge) }

        let footprint = makeFootprint(rectangle, surfaceY: surfaceY, height: top, pointCount: region.count)
        return .measured(FrameMeasurement(footprint: footprint, surfaceY: surfaceY,
                                          anchor: SIMD3(centroid.x, surfaceY + top / 2, centroid.z),
                                          outline: depth.edgeWorldPoints(of: region, members: members), flat: false))
    }

    private static func flatItem(mask: ForegroundMask, instance: UInt8, depth: DepthGrid, surfaceY: Float, tolerance: Float) -> FrameAnalysis? {
        // Only call it flat when LiDAR sees level depth inside the outline. A dark or shiny item
        // with missing depth would otherwise be reported as paper-thin.
        var heights: [Float] = []
        for index in depth.valid.indices where depth.valid[index]
            && mask.contains(depth.normalizedImagePoint(ofPixel: index), instance: instance, dilation: 0) {
            heights.append(depth.points[index].y - surfaceY)
        }
        guard heights.count >= 30, let high = Statistics.percentile(heights, 0.9), high < tolerance * 1.5 else { return nil }
        guard !mask.touchesBorder(instance) else { return .problem(.cutOff) }
        let edges = mask.boundary(instance: instance)
        let flat = edges.compactMap { depth.surfacePoint(throughImage: $0, height: 0, surfaceY: surfaceY) }
        guard flat.count >= 8, let rectangle = OrientedRectangle.minimumArea(enclosing: flat),
              rectangle.length > 0.02, rectangle.length < 1.0 else { return nil }
        // LiDAR can't resolve thickness this thin; report a nominal 2 mm for people to check.
        let footprint = makeFootprint(rectangle, surfaceY: surfaceY, height: 0.002, pointCount: flat.count)
        let center = SIMD3(rectangle.center.x, surfaceY + 0.001, rectangle.center.y)
        return .measured(FrameMeasurement(footprint: footprint, surfaceY: surfaceY, anchor: center,
                                          outline: flat.map { SIMD3($0.x, surfaceY, $0.y) }, flat: true))
    }

    private static func makeFootprint(_ rectangle: OrientedRectangle, surfaceY: Float, height: Float, pointCount: Int) -> ItemFootprint {
        func world(_ flat: SIMD2<Float>) -> SIMD3<Float> { SIMD3(flat.x, surfaceY, flat.y) }
        let length = simd_normalize(SIMD3(rectangle.lengthAxis.x, 0, rectangle.lengthAxis.y))
        let width = simd_normalize(SIMD3(rectangle.widthAxis.x, 0, rectangle.widthAxis.y))
        return ItemFootprint(
            dimensions: ScanDimensions(length: Double(rectangle.length) * 100,
                                       width: Double(rectangle.width) * 100,
                                       height: Double(height) * 100),
            center: world(rectangle.center),
            lengthDirection: length, widthDirection: width, upDirection: [0, 1, 0],
            corners: rectangle.corners.map(world), pointCount: pointCount)
    }
}

// MARK: - Depth

/// LiDAR depth lifted into world space, indexed by depth-map pixel.
nonisolated struct DepthGrid {
    let width: Int
    let height: Int
    /// World positions; only meaningful where `valid` is true.
    var points: [SIMD3<Float>]
    var valid: [Bool]
    var confident: [Bool]
    var depths: [Float]
    private let worldToCamera: simd_float4x4
    private let cameraToWorld: simd_float4x4
    private let imageSize: SIMD2<Float>
    private let focal: SIMD2<Float>
    private let principal: SIMD2<Float>

    init?(frame: ARFrame) {
        guard let data = frame.smoothedSceneDepth ?? frame.sceneDepth, let confidenceMap = data.confidenceMap else { return nil }
        let depthMap = data.depthMap
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        CVPixelBufferLockBaseAddress(confidenceMap, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(confidenceMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
        }
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap),
              let confidenceBase = CVPixelBufferGetBaseAddress(confidenceMap) else { return nil }
        width = CVPixelBufferGetWidth(depthMap)
        height = CVPixelBufferGetHeight(depthMap)
        guard width > 8, height > 8,
              CVPixelBufferGetWidth(confidenceMap) == width, CVPixelBufferGetHeight(confidenceMap) == height else { return nil }
        let depthRow = CVPixelBufferGetBytesPerRow(depthMap)
        let confidenceRow = CVPixelBufferGetBytesPerRow(confidenceMap)

        let resolution = frame.camera.imageResolution
        imageSize = SIMD2(Float(resolution.width), Float(resolution.height))
        let k = frame.camera.intrinsics
        focal = SIMD2(k[0][0], k[1][1])
        principal = SIMD2(k[2][0], k[2][1])
        cameraToWorld = frame.camera.transform
        worldToCamera = simd_inverse(cameraToWorld)

        let count = width * height
        var points = [SIMD3<Float>](repeating: .zero, count: count)
        var valid = [Bool](repeating: false, count: count)
        var confident = [Bool](repeating: false, count: count)
        var depths = [Float](repeating: 0, count: count)
        let scale = SIMD2(imageSize.x / Float(width), imageSize.y / Float(height))
        let medium = UInt8(ARConfidenceLevel.medium.rawValue)
        let high = UInt8(ARConfidenceLevel.high.rawValue)
        for v in 0..<height {
            let row = depthBase.advanced(by: v * depthRow).assumingMemoryBound(to: Float32.self)
            let quality = confidenceBase.advanced(by: v * confidenceRow).assumingMemoryBound(to: UInt8.self)
            for u in 0..<width {
                let d = row[u]
                guard d.isFinite, d > 0.05, d < ScanFrameAnalyzer.maximumDepth, quality[u] >= medium else { continue }
                let index = v * width + u
                let image = SIMD2((Float(u) + 0.5) * scale.x, (Float(v) + 0.5) * scale.y)
                let local = SIMD4((image.x - principal.x) / focal.x * d, -(image.y - principal.y) / focal.y * d, -d, 1)
                let world = cameraToWorld * local
                points[index] = SIMD3(world.x, world.y, world.z)
                valid[index] = true
                confident[index] = quality[u] >= high
                depths[index] = d
            }
        }
        self.points = points
        self.valid = valid
        self.confident = confident
        self.depths = depths
    }

    // MARK: Coordinates

    func normalizedImagePoint(ofPixel index: Int) -> CGPoint {
        CGPoint(x: (CGFloat(index % width) + 0.5) / CGFloat(width), y: (CGFloat(index / width) + 0.5) / CGFloat(height))
    }

    func normalizedImagePoint(of world: SIMD3<Float>) -> CGPoint? {
        let local = worldToCamera * SIMD4(world, 1)
        guard local.z < -0.01 else { return nil }
        let d = -local.z
        let x = (focal.x * local.x / d + principal.x) / imageSize.x
        let y = (-focal.y * local.y / d + principal.y) / imageSize.y
        guard x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: CGFloat(x), y: CGFloat(y))
    }

    func pixel(at normalized: CGPoint) -> (u: Int, v: Int)? {
        let u = Int(normalized.x * CGFloat(width)), v = Int(normalized.y * CGFloat(height))
        guard u >= 0, v >= 0, u < width, v < height else { return nil }
        return (u, v)
    }

    /// Where the camera ray through a normalised image point meets the plane `height` above the surface.
    func surfacePoint(throughImage normalized: CGPoint, height: Float, surfaceY: Float) -> SIMD2<Float>? {
        let image = SIMD2(Float(normalized.x) * imageSize.x, Float(normalized.y) * imageSize.y)
        let local = SIMD4((image.x - principal.x) / focal.x, -(image.y - principal.y) / focal.y, -1, 0)
        let direction = simd_normalize(SIMD3((cameraToWorld * local).x, (cameraToWorld * local).y, (cameraToWorld * local).z))
        let origin = SIMD3(cameraToWorld.columns.3.x, cameraToWorld.columns.3.y, cameraToWorld.columns.3.z)
        guard direction.y < -0.05 else { return nil }
        let t = (surfaceY + height - origin.y) / direction.y
        guard t > 0.05, t < ScanFrameAnalyzer.maximumDepth else { return nil }
        let hit = origin + direction * t
        return SIMD2(hit.x, hit.z)
    }

    func nearestValidPixel(to normalized: CGPoint, radius: Int) -> Int? {
        guard let (u, v) = pixel(at: normalized) else { return nil }
        var best: (index: Int, distance: Int)?
        for dv in -radius...radius {
            for du in -radius...radius {
                let x = u + du, y = v + dv
                guard x >= 0, y >= 0, x < width, y < height, valid[y * width + x] else { continue }
                let distance = du * du + dv * dv
                if best.map({ distance < $0.distance }) ?? true { best = (y * width + x, distance) }
            }
        }
        return best?.index
    }

    // MARK: Surface

    /// The support surface is the strongest level layer of depth below the target, measured by
    /// the same sensor as the item so offsets between ARKit planes and LiDAR don't matter.
    func estimateSurface(around seed: Int, eyeY: Float) -> Float? {
        let seedY = points[seed].y
        let nearby = window(around: seed, fraction: 0.45).filter { confident[$0] }.map { points[$0].y }
            .filter { $0 < eyeY - 0.12 }
        // Look below the aim point first, so the top of a large item isn't mistaken for the table.
        // If nothing lies below, the aim is on the table or a flat item lying on it.
        return strongestLayer(in: nearby.filter { $0 < seedY - 0.006 })
            ?? strongestLayer(in: nearby.filter { $0 <= seedY + 0.004 })
    }

    private func strongestLayer(in samples: [Float]) -> Float? {
        guard samples.count >= 150 else { return nil }
        var bins: [Int: Int] = [:]
        for y in samples { bins[Int(floor(y / 0.01)), default: 0] += 1 }
        guard let (bin, _) = bins.max(by: { lhs, rhs in
            let left = lhs.value + (bins[lhs.key + 1] ?? 0), right = rhs.value + (bins[rhs.key + 1] ?? 0)
            return left == right ? lhs.key > rhs.key : left < right
        }) else { return nil }
        let layer = samples.filter { $0 >= Float(bin) * 0.01 - 0.01 && $0 < Float(bin + 2) * 0.01 + 0.01 }
        guard layer.count >= max(80, samples.count / 6), let median = Statistics.percentile(layer, 0.5) else { return nil }
        return median
    }

    /// Re-centres a known surface on nearby level depth, correcting drift as the camera moves.
    func refinedSurface(near seed: Int, from surfaceY: Float) -> Float? {
        let offsets = window(around: seed, fraction: 0.5).filter { confident[$0] }
            .map { points[$0].y - surfaceY }.filter { abs($0) < 0.012 }
        guard offsets.count >= 80, let median = Statistics.percentile(offsets, 0.5) else { return nil }
        return surfaceY + median
    }

    /// Depth noise on the surface decides how low a point can be and still count as the item.
    func surfaceTolerance(near seed: Int, surfaceY: Float) -> Float {
        let offsets = window(around: seed, fraction: 0.5).filter { confident[$0] }
            .map { abs(points[$0].y - surfaceY) }.filter { $0 < 0.015 }
        guard offsets.count >= 50, let mad = Statistics.percentile(offsets, 0.5) else { return 0.006 }
        return min(0.010, max(0.003, mad * 1.4826 * 3))
    }

    private func window(around seed: Int, fraction: Double) -> [Int] {
        let u0 = seed % width, v0 = seed / width
        let ru = Int(Double(width) * fraction / 2), rv = Int(Double(height) * fraction / 2)
        var result: [Int] = []
        for v in stride(from: max(0, v0 - rv), to: min(height, v0 + rv), by: 2) {
            for u in stride(from: max(0, u0 - ru), to: min(width, u0 + ru), by: 2) where valid[v * width + u] {
                result.append(v * width + u)
            }
        }
        return result
    }

    // MARK: Item

    /// Flood fill across neighbouring pixels that stand above the surface and join without a depth jump.
    func growItem(from seed: Int, surfaceY: Float, tolerance: Float) -> [Int] {
        func raised(_ index: Int) -> Bool { valid[index] && points[index].y - surfaceY > tolerance }
        var start = raised(seed) ? seed : nil
        if start == nil {
            // The target can land just off a thin item; look a few pixels around it.
            let u0 = seed % width, v0 = seed / width
            var best = Int.max
            for dv in -6...6 {
                for du in -6...6 {
                    let x = u0 + du, y = v0 + dv
                    guard x >= 0, y >= 0, x < width, y < height, raised(y * width + x), du * du + dv * dv < best else { continue }
                    best = du * du + dv * dv
                    start = y * width + x
                }
            }
        }
        guard let start else { return [] }
        var visited = [Bool](repeating: false, count: width * height)
        var stack = [start]
        var region: [Int] = []
        visited[start] = true
        while let index = stack.popLast() {
            region.append(index)
            let u = index % width, v = index / width
            let point = points[index]
            let jump = max(Float(0.02), depths[index] * 0.05)
            for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let x = u + du, y = v + dv
                guard x >= 0, y >= 0, x < width, y < height else { continue }
                let next = y * width + x
                guard !visited[next], raised(next), simd_distance(points[next], point) < jump else { continue }
                visited[next] = true
                stack.append(next)
            }
        }
        return region
    }

    func membership(of region: [Int]) -> [Bool] {
        var members = [Bool](repeating: false, count: width * height)
        for index in region { members[index] = true }
        return members
    }

    private func isMember(_ members: [Bool], _ u: Int, _ v: Int) -> Bool {
        u >= 0 && v >= 0 && u < width && v < height && members[v * width + u]
    }

    func touchesBorder(_ region: [Int]) -> Bool {
        region.contains { index in
            let u = index % width, v = index / width
            return u <= 1 || v <= 1 || u >= width - 2 || v >= height - 2
        }
    }

    /// LiDAR pixels at an item's edge mix item and background, so they're dropped as low confidence
    /// and the footprint shrinks. Restore the dropped pixel along the camera ray, at the edge's height.
    func edgeExtension(of region: [Int], members: [Bool], surfaceY: Float, maxHeight: Float) -> [SIMD2<Float>] {
        var result: [SIMD2<Float>] = []
        for index in region {
            let u = index % width, v = index / width
            let h = min(maxHeight, max(0, points[index].y - surfaceY))
            for (du, dv) in [(1, 0), (-1, 0), (0, 1), (0, -1)] where !isMember(members, u + du, v + dv) {
                let edge = CGPoint(x: (CGFloat(u) + 0.5 + CGFloat(du)) / CGFloat(width),
                                   y: (CGFloat(v) + 0.5 + CGFloat(dv)) / CGFloat(height))
                if let point = surfacePoint(throughImage: edge, height: h, surfaceY: surfaceY),
                   simd_distance(point, SIMD2(points[index].x, points[index].z)) < 0.02 {
                    result.append(point)
                }
            }
        }
        return result
    }

    /// World positions of the region's boundary pixels, thinned to a few hundred for drawing.
    func edgeWorldPoints(of region: [Int], members: [Bool]) -> [SIMD3<Float>] {
        let edge = region.filter { index in
            let u = index % width, v = index / width
            return !isMember(members, u - 1, v) || !isMember(members, u + 1, v)
                || !isMember(members, u, v - 1) || !isMember(members, u, v + 1)
        }
        let step = max(1, edge.count / 400)
        return stride(from: 0, to: edge.count, by: step).map { points[edge[$0]] }
    }
}

// MARK: - Camera mask

/// Vision's foreground instance mask for the camera image. It labels each visible object, which
/// separates items that touch and keeps the true silhouette where LiDAR loses edge pixels.
nonisolated struct ForegroundMask {
    private let labels: [UInt8]
    let width: Int
    let height: Int

    init?(frame: ARFrame) {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: frame.capturedImage, orientation: .up)
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first else { return nil }
        let mask = observation.instanceMask
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return nil }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let fullWidth = CVPixelBufferGetWidth(mask), fullHeight = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        // Work at no more than 384 pixels wide; plenty for centimetre edges and cheap to scan.
        let step = max(1, Int((Double(fullWidth) / 384).rounded(.up)))
        width = fullWidth / step
        height = fullHeight / step
        guard width > 8, height > 8 else { return nil }
        var labels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = base.advanced(by: y * step * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width { labels[y * width + x] = row[x * step] }
        }
        self.labels = labels
    }

    private func label(_ x: Int, _ y: Int) -> UInt8 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return labels[y * width + x]
    }

    private func cell(_ normalized: CGPoint) -> (Int, Int) {
        (Int(normalized.x * CGFloat(width)), Int(normalized.y * CGFloat(height)))
    }

    func contains(_ normalized: CGPoint, instance: UInt8, dilation: Int) -> Bool {
        let (x, y) = cell(normalized)
        for dy in -dilation...dilation {
            for dx in -dilation...dilation where label(x + dx, y + dy) == instance { return true }
        }
        return false
    }

    /// The object most of the item's depth pixels fall on.
    func dominantInstance(in region: [Int], depth: DepthGrid) -> UInt8? {
        guard !region.isEmpty else { return nil }
        var counts = [Int](repeating: 0, count: 256)
        for index in region {
            let (x, y) = cell(depth.normalizedImagePoint(ofPixel: index))
            counts[Int(label(x, y))] += 1
        }
        guard let best = (1..<256).max(by: { counts[$0] < counts[$1] }), counts[best] * 2 >= region.count else { return nil }
        return UInt8(best)
    }

    func instance(near normalized: CGPoint) -> UInt8? {
        let (x, y) = cell(normalized)
        let radius = max(2, width / 40)
        var best: (label: UInt8, distance: Int)?
        for dy in -radius...radius {
            for dx in -radius...radius {
                let value = label(x + dx, y + dy)
                guard value != 0 else { continue }
                let distance = dx * dx + dy * dy
                if best.map({ distance < $0.distance }) ?? true { best = (value, distance) }
            }
        }
        return best?.label
    }

    func areaFraction(of instance: UInt8) -> Double {
        Double(labels.reduce(0) { $0 + ($1 == instance ? 1 : 0) }) / Double(labels.count)
    }

    func touchesBorder(_ instance: UInt8) -> Bool {
        for x in 0..<width where label(x, 0) == instance || label(x, height - 1) == instance { return true }
        for y in 0..<height where label(0, y) == instance || label(width - 1, y) == instance { return true }
        return false
    }

    /// Outer boundary cells of an instance, as normalised image points on the cell edge.
    func boundary(instance: UInt8) -> [CGPoint] {
        var result: [CGPoint] = []
        for y in 0..<height {
            for x in 0..<width where label(x, y) == instance {
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] where label(x + dx, y + dy) != instance {
                    result.append(CGPoint(x: (CGFloat(x) + 0.5 + CGFloat(dx) * 0.5) / CGFloat(width),
                                          y: (CGFloat(y) + 0.5 + CGFloat(dy) * 0.5) / CGFloat(height)))
                }
            }
        }
        return result
    }

    /// Silhouette edges dropped onto the surface at the height of the nearest item depth, so they
    /// restore the edges LiDAR misses without letting shadows or mask bleed widen the item.
    func silhouetteEdges(instance: UInt8, depth: DepthGrid, members: [Bool], surfaceY: Float, maxHeight: Float) -> [SIMD2<Float>] {
        var result: [SIMD2<Float>] = []
        let radius = 5
        for edge in boundary(instance: instance) {
            guard let (u, v) = depth.pixel(at: edge) else { continue }
            var nearest: (index: Int, distance: Int)?
            for dv in -radius...radius {
                for du in -radius...radius {
                    let x = u + du, y = v + dv
                    guard x >= 0, y >= 0, x < depth.width, y < depth.height, members[y * depth.width + x] else { continue }
                    let distance = du * du + dv * dv
                    if nearest.map({ distance < $0.distance }) ?? true { nearest = (y * depth.width + x, distance) }
                }
            }
            guard let nearest else { continue }
            let anchor = depth.points[nearest.index]
            let h = min(maxHeight, max(0, anchor.y - surfaceY))
            if let point = depth.surfacePoint(throughImage: edge, height: h, surfaceY: surfaceY),
               simd_distance(point, SIMD2(anchor.x, anchor.z)) < 0.03 {
                result.append(point)
            }
        }
        return result
    }
}
#endif
