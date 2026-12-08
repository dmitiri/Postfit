#if os(iOS)
import ARKit
import Foundation
import os
import simd

/// Tuning for reading ARKit frames, owned in one place.
nonisolated enum DepthPolicy {
    /// Processing every third frame keeps measurement around 20 times a second without starving rendering.
    static let processEveryNthFrame = 3
    /// While aiming only the surface point is needed, which is cheap, so it updates more often.
    static let aimEveryNthFrame = 2
    /// Reading every second depth pixel gives enough points for centimetre accuracy at a quarter of the cost.
    static let depthSampleStride = 2
    /// ARKit reports about 1000 in normal indoor light. Below this, depth and tracking degrade.
    static let lowLightIntensity: CGFloat = 300
    /// How long to look for a surface before suggesting a fix.
    static let surfaceSearchTimeout: TimeInterval = 10
    /// Item corners this close to the image edge suggest part of the item is cut off.
    static let frameEdgeMarginFraction: CGFloat = 0.03
    /// The reticle sits at the centre of the camera image.
    static let reticleImagePoint = CGPoint(x: 0.5, y: 0.5)
    static let pixelCentreOffset: Float = 0.5
}

/// What one processed frame tells the scanner.
nonisolated struct FrameUpdate: Sendable {
    enum State: Sendable {
        case noSurface
        /// Where the centre of the screen meets the surface, and the surface's up direction.
        case surface(point: SIMD3<Float>, normal: SIMD3<Float>)
        /// Still measuring, but this frame gave no usable reading.
        case measuringWithoutReading
        case measuring(SmoothedMeasurement, ItemFootprint, MeasurementQuality)
        case failed
    }

    let state: State
    let guidance: ScanGuidance?
    var measurementID: UUID? = nil
}

/// Turns ARKit frames into measurements on its own queue, away from the interface.
///
/// Measurement state belongs to `worker`. The delegate queue only admits a frame
/// when the worker is free, so slow analysis cannot build a backlog of camera buffers.
/// The admission flag is locked; onUpdate is assigned before the session starts.
nonisolated final class DepthFrameProcessor: NSObject, ARSessionDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.riodonald.postfit.depth", qos: .userInitiated)
    private let worker = DispatchQueue(label: "com.riodonald.postfit.depth.analysis", qos: .userInitiated)
    private let processingFrame = OSAllocatedUnfairLock(initialState: false)
    /// Assigned once, before the session starts.
    var onUpdate: (@Sendable (FrameUpdate) -> Void)?

    private enum Mode {
        case aiming
        /// Measuring the item under a fixed point, so the reading does not chase the camera.
        case measuring(seed: SIMD3<Float>, plane: SurfacePlane)
        case idle
    }

    private var measurer = ItemMeasurer()
    private var depthWindow: [(time: TimeInterval, points: [SIMD3<Float>])] = []
    private var lastSegmentationTime: TimeInterval = -1
    private var focused = false
    private var viewport = CGSize.zero
    private var orientation: UIInterfaceOrientation = .portrait
    private var measurementID: UUID?
    private let logger = Logger(subsystem: "com.riodonald.postfit", category: "Scanning")
    private var smoother = MeasurementSmoother()
    private var mode = Mode.aiming
    private var frameIndex = 0
    private var surfaceSearchStartedAt: TimeInterval?

    func startAiming() {
        worker.async {
            self.smoother.reset()
            self.mode = .aiming
            self.surfaceSearchStartedAt = nil
        }
    }

    func startMeasuring(at seed: SIMD3<Float>, normal: SIMD3<Float>, focused: Bool = false, measurementID: UUID? = nil, viewport: CGSize = .zero, orientation: UIInterfaceOrientation = .portrait) {
        worker.async {
            self.smoother.reset()
            self.viewport = viewport
            self.orientation = orientation
            self.depthWindow = []
            self.lastSegmentationTime = -1
            self.focused = focused
            self.measurementID = measurementID
            // A tighter desk exclusion helps thin items; keep confidence and point-count requirements.
            self.measurer = ItemMeasurer(planeTolerance: 0.005)
            self.mode = .measuring(seed: seed, plane: SurfacePlane(origin: seed, normal: normal))
        }
    }

    func stopMeasuring() {
        worker.async {
            self.mode = .idle
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let admitted = processingFrame.withLock { busy in
            guard !busy else { return false }
            busy = true
            return true
        }
        guard admitted else { return }

        worker.async {
            defer { self.processingFrame.withLock { $0 = false } }
            autoreleasepool {
                self.process(frame, in: session)
            }
        }
    }

    private func process(_ frame: ARFrame, in session: ARSession) {
        frameIndex += 1
        switch mode {
        case .idle:
            return
        case .aiming:
            guard frameIndex.isMultiple(of: DepthPolicy.aimEveryNthFrame) else { return }
            onUpdate?(aim(frame, in: session))
        case .measuring(let seed, let plane):
            guard frameIndex.isMultiple(of: DepthPolicy.processEveryNthFrame),
                  frame.timestamp - lastSegmentationTime >= 0.4 else { return }
            lastSegmentationTime = frame.timestamp
            var update = measure(frame, seed: seed, plane: plane)
            update.measurementID = measurementID
            onUpdate?(update)
        }
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        logger.error("AR session failed: \(error.localizedDescription, privacy: .public)")
        worker.async {
            self.onUpdate?(FrameUpdate(state: .failed, guidance: nil))
        }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        worker.async {
            self.mode = .idle
            self.smoother.reset()
        }
        // Temporary interruptions are resumed by the owner; do not report a permanent failure.
    }

    private func aim(_ frame: ARFrame, in session: ARSession) -> FrameUpdate {
        let query = frame.raycastQuery(
            from: DepthPolicy.reticleImagePoint,
            allowing: .existingPlaneInfinite,
            alignment: .horizontal
        )
        guard let hit = session.raycast(query).first, let planeAnchor = hit.anchor as? ARPlaneAnchor else {
            let started = surfaceSearchStartedAt ?? frame.timestamp
            surfaceSearchStartedAt = started
            let searchTooLong = frame.timestamp - started > DepthPolicy.surfaceSearchTimeout
            return FrameUpdate(
                state: .noSurface,
                guidance: environmentGuidance(for: frame) ?? (searchTooLong ? .surfaceNotFound : nil)
            )
        }
        surfaceSearchStartedAt = nil
        let point = SIMD3(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y, hit.worldTransform.columns.3.z)
        let up = planeAnchor.transform.columns.1
        return FrameUpdate(state: .surface(point: point, normal: SIMD3(up.x, up.y, up.z)), guidance: environmentGuidance(for: frame))
    }

    private func measure(_ frame: ARFrame, seed: SIMD3<Float>, plane: SurfacePlane) -> FrameUpdate {
        let environment = environmentGuidance(for: frame)
        guard case .normal = frame.camera.trackingState else {
            smoother.reset()
            return FrameUpdate(state: .measuringWithoutReading, guidance: environment ?? .moveSlowly)
        }
        guard let points = worldPoints(from: frame, target: seed) else {
            return FrameUpdate(state: .measuringWithoutReading, guidance: environment ?? .notEnoughDepth)
        }

        // Brief world-space accumulation fills intermittent depth holes. Reapply the
        // current mask to every sample so background points cannot accumulate into the item.
        depthWindow.removeAll { frame.timestamp - $0.time > 1.2 }
        depthWindow.append((frame.timestamp, points))
        if depthWindow.count > 4 { depthWindow.removeFirst(depthWindow.count - 4) }
        // Preserve nearby edge samples on small items instead of merging them into 3 mm cells.
        var occupied = Set<SIMD3<Int32>>()
        let combined = depthWindow.reversed().flatMap { $0.points }.filter { point in
            let cell = SIMD3<Int32>(Int32(floor(point.x / 0.0015)), Int32(floor(point.y / 0.0015)), Int32(floor(point.z / 0.0015)))
            return occupied.insert(cell).inserted
        }
        guard let selection = CameraObjectMask.select(in: frame, seed: seed, points: combined) else {
            depthWindow = []
            return FrameUpdate(state: .measuringWithoutReading, guidance: .fitWholeItem)
        }
        // Vision supplies object identity. Do not split its disconnected depth patches
        // into unrelated objects, or crop away its edges at the old focal rectangle.
        let outcome = measurer.measure(points: selection.points, on: plane, near: seed, isolatedObject: true)
        switch outcome {
        case .noItemNearReticle:
            smoother.reset()
            return FrameUpdate(state: .measuringWithoutReading, guidance: environment ?? .objectTooCloseToSupport)
        case .insufficientPoints:
            smoother.reset()
            return FrameUpdate(state: .measuringWithoutReading, guidance: environment ?? .notEnoughDepth)
        case .measured(let footprint):
            // A small depth patch must not stand in for the full camera silhouette.
            var coverage = CGRect.null
            for point in selection.points where plane.height(of: point) > measurer.planeTolerance {
                let pixel = frame.camera.projectPoint(point, orientation: .landscapeRight, viewportSize: selection.imageSize)
                coverage = coverage.union(CGRect(x: pixel.x, y: pixel.y, width: 1, height: 1))
            }
            let toleranceX = selection.bounds.width * 0.08
            let toleranceY = selection.bounds.height * 0.08
            if coverage.isNull
                || coverage.minX > selection.bounds.minX + toleranceX
                || coverage.maxX < selection.bounds.maxX - toleranceX
                || coverage.minY > selection.bounds.minY + toleranceY
                || coverage.maxY < selection.bounds.maxY - toleranceY {
                return FrameUpdate(state: .measuringWithoutReading, guidance: .incompleteObjectDepth)
            }
            guard footprint.dimensions.isPhysicallyValid else {
                smoother.reset()
                return FrameUpdate(state: .measuringWithoutReading, guidance: .notEnoughDepth)
            }
            let smoothed = smoother.add(footprint.dimensions)
            let quality = MeasurementQuality.assess(spreadCm: smoothed.spreadCm, pointCount: footprint.pointCount)
            let windowFull = smoothed.sampleCount == smoother.windowSize
            let unsteady = windowFull
                && smoothed.spreadCm > MeasurementPolicy.stabilityToleranceCm * MeasurementPolicy.unsteadySpreadMultiple
            return FrameUpdate(
                state: .measuring(smoothed, footprint, quality),
                guidance: environment ?? (unsteady ? .holdSteady : nil)
            )
        }
    }

    /// Tracking and lighting problems, which matter in every mode.
    private func environmentGuidance(for frame: ARFrame) -> ScanGuidance? {
        let ambient = frame.lightEstimate?.ambientIntensity ?? DepthPolicy.lowLightIntensity
        return guidance(for: frame.camera.trackingState)
            ?? (ambient < DepthPolicy.lowLightIntensity ? .moreLight : nil)
    }

    private func guidance(for state: ARCamera.TrackingState) -> ScanGuidance? {
        switch state {
        case .normal:
            nil
        case .notAvailable:
            .moveSlowly
        case .limited(let reason):
            switch reason {
            case .excessiveMotion: .moveSlowly
            case .insufficientFeatures: .addTexture
            case .relocalizing: .resumingTracking
            case .initializing: nil
            @unknown default: .moveSlowly
            }
        }
    }

    /// Reads LiDAR depth that ARKit is at least moderately confident in and lifts it into world space.
    /// Smoothed depth averages a few frames, which removes most of the shimmer on dark and small items.
    private func worldPoints(from frame: ARFrame, target: SIMD3<Float>?, raw: Bool = false) -> [SIMD3<Float>]? {
        guard let depthData = raw ? frame.sceneDepth : (frame.smoothedSceneDepth ?? frame.sceneDepth),
              let confidenceMap = depthData.confidenceMap else { return nil }
        let depthMap = depthData.depthMap

        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        CVPixelBufferLockBaseAddress(confidenceMap, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(confidenceMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
        }
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap),
              let confidenceBase = CVPixelBufferGetBaseAddress(confidenceMap) else { return nil }

        let width = CVPixelBufferGetWidth(depthMap)
        let height = CVPixelBufferGetHeight(depthMap)
        let depthRowBytes = CVPixelBufferGetBytesPerRow(depthMap)
        let confidenceRowBytes = CVPixelBufferGetBytesPerRow(confidenceMap)

        // Camera intrinsics describe the full-resolution image. The depth map is smaller, so scale them down.
        let resolution = frame.camera.imageResolution
        let scaleX = Float(width) / Float(resolution.width)
        let scaleY = Float(height) / Float(resolution.height)
        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics[0][0] * scaleX
        let fy = intrinsics[1][1] * scaleY
        let cx = intrinsics[2][0] * scaleX
        let cy = intrinsics[2][1] * scaleY
        let cameraToWorld = frame.camera.transform
        let minimumConfidence = UInt8(ARConfidenceLevel.medium.rawValue)

        var points: [SIMD3<Float>] = []
        points.reserveCapacity(width * height)
        for v in 0..<height {
            let depthRow = depthBase.advanced(by: v * depthRowBytes).assumingMemoryBound(to: Float32.self)
            let confidenceRow = confidenceBase.advanced(by: v * confidenceRowBytes).assumingMemoryBound(to: UInt8.self)
            for u in 0..<width {
                // Keep every available depth pixel; the object mask removes the surroundings.
                guard confidenceRow[u] >= minimumConfidence else { continue }
                let depth = depthRow[u]
                guard depth > 0, depth < MeasurementPolicy.maximumDepthM else { continue }
                // ARKit's camera looks down negative Z with Y up, while image rows grow downwards.
                let x = (Float(u) + DepthPolicy.pixelCentreOffset - cx) * depth / fx
                let y = (Float(v) + DepthPolicy.pixelCentreOffset - cy) * depth / fy
                let world = cameraToWorld * SIMD4<Float>(x, -y, -depth, 1)
                points.append(SIMD3(world.x, world.y, world.z))
            }
        }
        return points.isEmpty ? nil : points
    }

    /// True when any corner of the item sits at the edge of the camera image.
    private func isCutOff(_ footprint: ItemFootprint, in frame: ARFrame) -> Bool {
        let size = frame.camera.imageResolution
        let marginX = size.width * DepthPolicy.frameEdgeMarginFraction
        let marginY = size.height * DepthPolicy.frameEdgeMarginFraction
        let lift = footprint.upDirection * Float(footprint.dimensions.height / MeasurementPolicy.centimetresPerMetre)
        let corners = footprint.corners + footprint.corners.map { $0 + lift }
        return corners.contains { corner in
            if viewport.width > 0 {
                let point = frame.camera.projectPoint(corner, orientation: orientation, viewportSize: viewport)
                return !ScanFocus.rect(in: viewport).insetBy(dx: 4, dy: 4).contains(point)
            }
            let projected = frame.camera.projectPoint(corner, orientation: .landscapeRight, viewportSize: size)
            return projected.x < marginX || projected.x > size.width - marginX
                || projected.y < marginY || projected.y > size.height - marginY
        }
    }
}

#endif
