#if os(iOS)
import ARKit
import CoreGraphics
import Vision

/// Runs on the depth processor's serial queue. Masks and depth always use the same frame.
nonisolated enum CameraObjectMask {
    struct Selection: Sendable {
        let edgeSegments: [CGPoint]
        let points: [SIMD3<Float>]
        let bounds: CGRect
        let imageSize: CGSize
        let supportOrigin: SIMD3<Float>?
    }

    static func select(in frame: ARFrame, seed: SIMD3<Float>?, points: [SIMD3<Float>], imageTarget: CGPoint? = nil, improvedSupport: Bool = false) -> Selection? {
        guard #available(iOS 17.0, *) else { return nil }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: frame.capturedImage, orientation: .up)
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return nil }
            let mask = observation.instanceMask
            guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return nil }
            CVPixelBufferLockBaseAddress(mask, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
            let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
            let stride = CVPixelBufferGetBytesPerRow(mask)
            let size = CGSize(width: CGFloat(width), height: CGFloat(height))
            let target: CGPoint
            if let imageTarget {
                target = CGPoint(x: imageTarget.x * size.width, y: imageTarget.y * size.height)
            } else if let seed {
                target = frame.camera.projectPoint(seed, orientation: .landscapeRight, viewportSize: size)
            } else { return nil }
            guard target.x.isFinite, target.y.isFinite,
                  CGRect(origin: .zero, size: size).contains(target) else { return nil }
            func label(_ x: Int, _ y: Int) -> UInt8 {
                base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)[x]
            }
            let selected = label(Int(target.x), Int(target.y))
            guard selected != 0 else { return nil }
            var bounds = CGRect.null
            var edges: [CGPoint] = []
            for y in 0..<height {
                for x in 0..<width where label(x, y) == selected {
                    bounds = bounds.union(CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1))
                    // Store real mask boundary segments, including concave edges.
                    func segment(_ ax: Int, _ ay: Int, _ bx: Int, _ by: Int) {
                        edges.append(CGPoint(x: CGFloat(ax) / CGFloat(width), y: CGFloat(ay) / CGFloat(height)))
                        edges.append(CGPoint(x: CGFloat(bx) / CGFloat(width), y: CGFloat(by) / CGFloat(height)))
                    }
                    if x == 0 || label(x - 1, y) != selected { segment(x, y, x, y + 1) }
                    if x == width - 1 || label(x + 1, y) != selected { segment(x + 1, y, x + 1, y + 1) }
                    if y == 0 || label(x, y - 1) != selected { segment(x, y, x + 1, y) }
                    if y == height - 1 || label(x, y + 1) != selected { segment(x, y + 1, x + 1, y + 1) }
                }
            }
            // Reject an object cut off by the camera image.
            guard !bounds.isNull, bounds.minX > 1, bounds.minY > 1,
                  bounds.maxX < CGFloat(width - 1), bounds.maxY < CGFloat(height - 1) else { return nil }
            let selectedPoints = points.filter { point in
                let pixel = frame.camera.projectPoint(point, orientation: .landscapeRight, viewportSize: size)
                guard pixel.x.isFinite, pixel.y.isFinite, pixel.x >= 0, pixel.y >= 0,
                      pixel.x < CGFloat(width), pixel.y < CGFloat(height) else { return false }
                return label(Int(pixel.x), Int(pixel.y)) == selected
            }
            let ground = backgroundSupport(in: frame, bounds: bounds, maskSize: size, label: label)
                ?? (improvedSupport ? nearbySupport(in: frame, bounds: bounds, maskSize: size, label: label) : nil)
            return Selection(edgeSegments: edges, points: selectedPoints, bounds: bounds, imageSize: size, supportOrigin: ground)
        } catch { return nil }
    }
    /// Background depth is used only for the support plane, never for object dimensions.
    private static func backgroundSupport(in frame: ARFrame, bounds: CGRect, maskSize: CGSize,
                                          label: (Int, Int) -> UInt8) -> SIMD3<Float>? {
        // Try both sources: raw depth can have holes on glossy/dark tables even when
        // temporally smoothed depth has a usable surrounding support patch.
        if let raw = frame.sceneDepth,
           let support = backgroundSupport(in: frame, data: raw, bounds: bounds, maskSize: maskSize, label: label) {
            return support
        }
        guard let smoothed = frame.smoothedSceneDepth else { return nil }
        return backgroundSupport(in: frame, data: smoothed, bounds: bounds, maskSize: maskSize, label: label)
    }

    /// A second, local pass avoids letting distant walls dominate a small table patch.
    /// Runs only when the unchanged support search fails and the user opts in.
    private static func nearbySupport(in frame: ARFrame, bounds: CGRect, maskSize: CGSize,
                                      label: (Int, Int) -> UInt8) -> SIMD3<Float>? {
        for data in [frame.sceneDepth, frame.smoothedSceneDepth].compactMap({ $0 }) {
            if let point = backgroundSupport(in: frame, data: data, bounds: bounds,
                maskSize: maskSize, label: label, localPass: true) { return point }
        }
        return nil
    }

    private static func backgroundSupport(in frame: ARFrame, data: ARDepthData,
                                          bounds: CGRect, maskSize: CGSize,
                                          label: (Int, Int) -> UInt8, localPass: Bool = false) -> SIMD3<Float>? {
        guard let confidence = data.confidenceMap else { return nil }
        let depth = data.depthMap
        CVPixelBufferLockBaseAddress(depth, .readOnly)
        CVPixelBufferLockBaseAddress(confidence, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(depth, .readOnly)
            CVPixelBufferUnlockBaseAddress(confidence, .readOnly)
        }
        guard let db = CVPixelBufferGetBaseAddress(depth),
              let cb = CVPixelBufferGetBaseAddress(confidence) else { return nil }
        let w = CVPixelBufferGetWidth(depth), h = CVPixelBufferGetHeight(depth)
        guard CVPixelBufferGetWidth(confidence) == w, CVPixelBufferGetHeight(confidence) == h else { return nil }
        let k = frame.camera.intrinsics
        let sx = Float(w) / Float(frame.camera.imageResolution.width)
        let sy = Float(h) / Float(frame.camera.imageResolution.height)
        let region = localPass
            ? bounds.insetBy(dx: -max(8, bounds.width * 0.20), dy: -max(8, bounds.height * 0.20))
            : bounds.insetBy(dx: -max(maskSize.width * 0.12, bounds.width * 0.65),
                            dy: -max(maskSize.height * 0.12, bounds.height * 0.65))
        let sampleStride = localPass ? 1 : 2
        let minimumConfidence = localPass ? ARConfidenceLevel.high : .medium
        var samples: [SIMD3<Float>] = []
        for y in stride(from: 0, to: h, by: sampleStride) {
            let dr = db.advanced(by: y * CVPixelBufferGetBytesPerRow(depth)).assumingMemoryBound(to: Float.self)
            let cr = cb.advanced(by: y * CVPixelBufferGetBytesPerRow(confidence)).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: 0, to: w, by: sampleStride) {
                let mx = min(Int(maskSize.width) - 1, Int((CGFloat(x) + 0.5) / CGFloat(w) * maskSize.width))
                let my = min(Int(maskSize.height) - 1, Int((CGFloat(y) + 0.5) / CGFloat(h) * maskSize.height))
                guard region.contains(CGPoint(x: CGFloat(mx), y: CGFloat(my))), label(mx, my) == 0,
                      cr[x] >= UInt8(minimumConfidence.rawValue) else { continue }
                // Leave a margin at the silhouette to avoid mixed foreground/background depth.
                let margin = 3
                guard label(max(0, mx - margin), my) == 0,
                      label(min(Int(maskSize.width) - 1, mx + margin), my) == 0,
                      label(mx, max(0, my - margin)) == 0,
                      label(mx, min(Int(maskSize.height) - 1, my + margin)) == 0 else { continue }
                let z = dr[x]
                guard z.isFinite, z > 0.1, z < MeasurementPolicy.maximumDepthM else { continue }
                let camera = SIMD4<Float>((Float(x) - k[2][0] * sx) * z / (k[0][0] * sx),
                                          -(Float(y) - k[2][1] * sy) * z / (k[1][1] * sy), -z, 1)
                let world = frame.camera.transform * camera
                guard world.y < frame.camera.transform.columns.3.y - 0.1 else { continue }
                samples.append(SIMD3(world.x, world.y, world.z))
            }
        }
        guard samples.count >= 40 else { return nil }
        // Horizontal consensus: a wall produces a vertical spread instead of a broad level patch.
        let bins = Dictionary(grouping: samples, by: { Int(floor($0.y / 0.015)) })
        var best: [SIMD3<Float>] = []
        for key in bins.keys {
            let group = (bins[key] ?? []) + (bins[key + 1] ?? [])
            guard group.count >= 40, group.count > best.count else { continue }
            let center = group.reduce(SIMD3<Float>.zero, +) / Float(group.count)
            var xx: Float = 0, zz: Float = 0, xz: Float = 0
            for point in group {
                let d = point - center
                xx += d.x * d.x; zz += d.z * d.z; xz += d.x * d.z
            }
            let n = Float(group.count)
            xx /= n; zz /= n; xz /= n
            let minor = (xx + zz - sqrt(max(0, (xx - zz) * (xx - zz) + 4 * xz * xz))) / 2
            // Require a two-dimensional patch (2 cm spread on its narrow axis),
            // not a thin stripe on a wall. The old 4 cm spread rejected nearby small patches.
            guard minor > 0.0004 else { continue }
            let heightVariance = group.reduce(Float.zero) { $0 + ($1.y - center.y) * ($1.y - center.y) } / n
            guard heightVariance < minor * 0.2 else { continue }
            best = group
        }
        guard best.count >= max(40, samples.count / 4) else { return nil }
        let sorted = best.map(\.y).sorted()
        var origin = best.reduce(SIMD3<Float>.zero, +) / Float(best.count)
        origin.y = sorted[sorted.count / 2]
        return origin
    }

}
// The retained frame is immutable; Vision runs away from the UI thread.
nonisolated struct ObjectOutlineFrame: @unchecked Sendable {
    let frame: ARFrame
    let imageTarget: CGPoint
    var improvedSupport = false
    func detect() -> CameraObjectMask.Selection? {
        CameraObjectMask.select(in: frame, seed: nil, points: [], imageTarget: imageTarget, improvedSupport: improvedSupport)
    }
}
#endif
