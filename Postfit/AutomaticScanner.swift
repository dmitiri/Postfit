#if os(iOS)
import ARKit
import RealityKit
import Observation

@MainActor @Observable final class AutomaticScanner {
    enum Stage { case surface, object, measuring, result }
    var stage: Stage = .surface
    var message = "Point at an object to scan. Tap to choose it."
    var ready = false
    var progress = 0.0
    var reading: Dimensions?
    var quality = ""
    @ObservationIgnored private var dragState = BoxDragState()
    @ObservationIgnored private var placementOffset = SIMD3<Float>.zero
    var failed = false
    var carrier = ShippingCarrier.canadaPost
    var targetPoint: CGPoint?
    var edgePoints: [CGPoint] = []
    var objectBoundary: [CGPoint] = []
    var identifyingObject = false
    @ObservationIgnored private var outlining = false
    @ObservationIgnored private var lastOutlineTime: TimeInterval = -1
    @ObservationIgnored private var lastObjectTime: TimeInterval = -1
    @ObservationIgnored private var depthSupport: SIMD3<Float>?
    @ObservationIgnored private var measurementLocked = false
    @ObservationIgnored private var tappedPoint: CGPoint?
    @ObservationIgnored private var lockedTarget: SIMD3<Float>?
    @ObservationIgnored private var measurementID = UUID()
    @ObservationIgnored weak var view: ARView?
    @ObservationIgnored private var processor: DepthFrameProcessor?
    @ObservationIgnored private var support: SurfacePlane?
    @ObservationIgnored private var candidate: SIMD3<Float>?
    @ObservationIgnored private var outline: AnchorEntity?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var supportSearchStartedAt = Date()
    @ObservationIgnored private var estimatedSupport: SIMD3<Float>?
    @ObservationIgnored private var stableSurfaceID: UUID?
    @ObservationIgnored private var stableAimCount = 0
    @ObservationIgnored private var measuringSince = Date()
    @ObservationIgnored private var resultFootprint: ItemFootprint?

    static var supported: Bool {
        ARWorldTrackingConfiguration.isSupported &&
        ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    func start(in view: ARView) {
        supportSearchStartedAt = Date()
        suspended = false
        measurementLocked = false
        objectBoundary = []
        lastObjectTime = -1
        depthSupport = nil
        self.view = view
        stage = .surface
        stableSurfaceID = nil
        stableAimCount = 0
        resultFootprint = nil
        tappedPoint = nil
        targetPoint = nil
        lockedTarget = nil
        support = nil
        candidate = nil
        reading = nil
        progress = 0
        ready = false
        failed = false
        outline?.removeFromParent()
        outline = nil
        message = "Point at an object to scan. Tap to choose it."
        let processor = DepthFrameProcessor()
        self.processor = processor
        let generation = UUID()
        self.generation = generation
        processor.onUpdate = { [weak self] update in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.apply(update)
            }
        }
        processor.stopMeasuring()
        view.session.delegateQueue = processor.queue
        view.session.delegate = processor
        let configuration = SurfaceTracking.configuration(horizontalOnly: true)
        configuration.planeDetection = [.horizontal]
        configuration.isAutoFocusEnabled = true
        configuration.frameSemantics = [.sceneDepth]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func suspend() {
        guard !suspended else { return }
        suspended = true
        processor?.stopMeasuring()
        view?.session.pause()
    }

    func resume() {
        guard let view else { return }
        guard processor != nil else { start(in: view); return }
        guard suspended else { return }
        suspended = false
        if let configuration = view.session.configuration {
            view.session.run(configuration)
        }
        if stage != .result {
            targetObject(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
        }
    }

    func stop() {
        generation = UUID()
        processor?.stopMeasuring()
        view?.session.pause()
        view?.session.delegate = nil
        processor = nil
        ready = false
    }

    func reset() {
        placementOffset = .zero
        stop()
        outline?.removeFromParent()
        outline = nil
        support = nil
        candidate = nil
        reading = nil
        progress = 0
        failed = false
        stage = .surface
        message = "Point at an object to scan. Tap to choose it."
        if let view { start(in: view) }
    }

    @objc func targetObject(_ gesture: UITapGestureRecognizer) {
        guard let view, !failed else { return }
        targetObject(at: gesture.location(in: view))
    }

    @objc func holdObject(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let view, !failed else { return }
        targetObject(at: gesture.location(in: view))
    }

    private func targetObject(at point: CGPoint) {
        supportSearchStartedAt = Date()
        guard stage != .result else { return }
        objectBoundary = []
        lastObjectTime = -1
        depthSupport = nil
        measurementLocked = false
        guard let view else { return }
        guard ScanFocus.rect(in: view.bounds.size).contains(point) else { return }
        tappedPoint = CGPoint(x: point.x / max(1, view.bounds.width), y: point.y / max(1, view.bounds.height))
        targetPoint = point
        lockedTarget = nil
        measurementID = UUID()
        processor?.stopMeasuring()
        outline?.removeFromParent()
        outline = nil
        reading = nil
        resultFootprint = nil
        progress = 0
        stableAimCount = 0
        support = nil
        stableSurfaceID = nil
        stage = .surface
        message = "Scanning selected object…"
        updateAim()
    }

    private func beginMeasurement(at point: SIMD3<Float>, normal: SIMD3<Float>) {
        measurementID = UUID()
        lockedTarget = point
        processor?.startMeasuring(at: point, normal: normal, focused: tappedPoint != nil, measurementID: measurementID, viewport: view?.bounds.size ?? .zero, orientation: view?.window?.windowScene?.interfaceOrientation ?? .portrait)
    }

    func updateAim() {
        guard !suspended else { return }
        updateObjectBoundary()
        // Object outlines replace scene-wide depth dots.
        edgePoints = []
        if let view, let lockedTarget {
            targetPoint = view.project(lockedTarget)
        }
        if stage == .measuring, reading == nil, Date().timeIntervalSince(measuringSince) > 8 {
            processor?.stopMeasuring()
            stage = .surface
            stableAimCount = 0
            support = nil
        }
        guard !failed, stage == .surface || stage == .object, let view else { return }
        ready = false
        candidate = nil
        if let guidance = SurfaceTracking.guidance(in: view) {
            message = guidance
            stableAimCount = 0
            return
        }
        let center = tappedPoint.map { CGPoint(x: $0.x * view.bounds.width, y: $0.y * view.bounds.height) }
            ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if tappedPoint != nil { targetPoint = center }
        guard let frame = view.session.currentFrame, frame.timestamp - lastObjectTime < 1.5 else {
            message = "Looking for your item. Centre it or tap it."
            return
        }
        if stage == .surface {
            // Search multiple rings around the target without asking the user to select a surface.
            var hits: [ARRaycastResult] = []
            let offsets = [CGPoint(x: -0.2, y: 0), CGPoint(x: 0.2, y: 0),
                           CGPoint(x: -0.15, y: 0.2), CGPoint(x: 0.15, y: 0.2),
                           CGPoint(x: -0.15, y: -0.2), CGPoint(x: 0.15, y: -0.2),
                           CGPoint(x: -0.08, y: 0.08), CGPoint(x: 0.08, y: 0.08),
                           CGPoint(x: -0.32, y: 0), CGPoint(x: 0.32, y: 0),
                           CGPoint(x: 0, y: 0.32), CGPoint(x: 0, y: -0.32)]
            for offset in offsets {
                let point = CGPoint(x: min(view.bounds.width - 1, max(1, center.x + view.bounds.width * offset.x)),
                                    y: min(view.bounds.height - 1, max(1, center.y + view.bounds.height * offset.y)))
                hits += view.raycast(from: point,
                                     allowing: .existingPlaneGeometry, alignment: .horizontal)
            }
            let candidates = hits.filter { hit in
                guard let plane = hit.anchor as? ARPlaneAnchor,
                      plane.extent.x * plane.extent.z >= 0.06,
                      let camera = view.session.currentFrame?.camera.transform.columns.3 else { return false }
                let distance = simd_distance(camera, hit.worldTransform.columns.3)
                return distance < MeasurementPolicy.maximumDepthM && hit.worldTransform.columns.3.y < camera.y - 0.15
                    && (plane.classification == .table || plane.classification == .floor || plane.classification == .none)
            }
            let hit = candidates.first(where: { ($0.anchor as? ARPlaneAnchor)?.classification == .table })
                ?? candidates.max(by: { $0.worldTransform.columns.3.y < $1.worldTransform.columns.3.y })
            // A mapped plane can remain usable even when the object obscures the raycast samples.
            let mapped = mappedSupport(in: view, at: center)
            guard let plane = mapped ?? (hit?.anchor as? ARPlaneAnchor) else {
                if let estimated = depthSupport ?? meshSupport(in: view, around: center) {
                    if let previous = estimatedSupport, abs(previous.y - estimated.y) < 0.008 {
                        stableAimCount += 1
                    } else { stableAimCount = 1 }
                    estimatedSupport = estimated
                    if stableAimCount >= 4 {
                        support = SurfacePlane(origin: estimated, normal: [0, 1, 0])
                        stage = .object
                        stableAimCount = 0
                    }
                } else {
                    stableAimCount = 0
                    estimatedSupport = nil
                }
                message = Date().timeIntervalSince(supportSearchStartedAt) > 8
                    ? "Table depth is unclear. Try a slight side angle, or use Points in Measure."
                    : "Object found. Locating the surface beneath it…"
                return
            }
            if stableSurfaceID == plane.identifier { stableAimCount += 1 }
            else { stableSurfaceID = plane.identifier; stableAimCount = 1 }
            let p = plane.transform * SIMD4<Float>(plane.center.x, plane.center.y, plane.center.z, 1)
            candidate = SIMD3(p.x, p.y, p.z)
            ready = true
            message = "Preparing scan…"
            if stableAimCount >= 4 {
                support = SurfacePlane(origin: SIMD3(p.x, p.y, p.z), normal: [0, 1, 0])
                stage = .object
                stableAimCount = 0
            }
        } else if let support, let ray = view.ray(through: center) {
            // Project through the object onto the selected table; never use the object's top as its base.
            let denominator = simd_dot(ray.direction, support.normal)
            guard abs(denominator) > 0.05 else { return }
            let distance = simd_dot(support.origin - ray.origin, support.normal) / denominator
            guard distance > 0.1, distance < MeasurementPolicy.maximumDepthM else {
                message = "Move closer and look down at the object."
                return
            }
            candidate = ray.origin + ray.direction * distance
            ready = true
            message = "Keep the object centered and hold steady."
            stableAimCount += 1
            if stableAimCount >= 2 {
                reading = nil
                progress = 0
                stage = .measuring
                ready = false
                measuringSince = Date()
                beginMeasurement(at: ray.origin + ray.direction * distance, normal: support.normal)
            }
        }
    }

    // Depth discontinuities are edge candidates, not semantic object recognition.
    // Project through world space so the dots follow the camera's actual orientation.
    private func updateDepthEdges() {
        guard stage != .result, let view, let frame = view.session.currentFrame,
              case .normal = frame.camera.trackingState,
              let data = frame.sceneDepth ?? frame.smoothedSceneDepth,
              let confidence = data.confidenceMap else { edgePoints = []; return }
        let depth = data.depthMap
        CVPixelBufferLockBaseAddress(depth, .readOnly)
        CVPixelBufferLockBaseAddress(confidence, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(depth, .readOnly)
            CVPixelBufferUnlockBaseAddress(confidence, .readOnly)
        }
        guard let base = CVPixelBufferGetBaseAddress(depth),
              let confidenceBase = CVPixelBufferGetBaseAddress(confidence) else { edgePoints = []; return }
        let width = CVPixelBufferGetWidth(depth), height = CVPixelBufferGetHeight(depth)
        let rowBytes = CVPixelBufferGetBytesPerRow(depth)
        let confidenceBytes = CVPixelBufferGetBytesPerRow(confidence)
        let intrinsics = frame.camera.intrinsics
        let sx = Float(width) / Float(frame.camera.imageResolution.width)
        let sy = Float(height) / Float(frame.camera.imageResolution.height)
        var dots: [CGPoint] = []
        for v in stride(from: 2, to: height - 2, by: 3) {
            let row = base.advanced(by: v * rowBytes).assumingMemoryBound(to: Float.self)
            let below = base.advanced(by: (v + 2) * rowBytes).assumingMemoryBound(to: Float.self)
            let quality = confidenceBase.advanced(by: v * confidenceBytes).assumingMemoryBound(to: UInt8.self)
            let belowQuality = confidenceBase.advanced(by: (v + 2) * confidenceBytes).assumingMemoryBound(to: UInt8.self)
            for u in stride(from: 2, to: width - 2, by: 3) {
                let d = row[u]
                guard quality[u] >= 1, d.isFinite, d > 0.1, d < MeasurementPolicy.maximumDepthM else { continue }
                let threshold = max(Float(0.008), d * 0.012)
                let horizontal = quality[u + 2] >= 1 && row[u + 2].isFinite && row[u + 2] > d + threshold
                let vertical = belowQuality[u] >= 1 && below[u].isFinite && below[u] > d + threshold
                guard horizontal || vertical else { continue }
                let x = (Float(u) - intrinsics[2][0] * sx) * d / (intrinsics[0][0] * sx)
                let y = (Float(v) - intrinsics[2][1] * sy) * d / (intrinsics[1][1] * sy)
                let world = frame.camera.transform * SIMD4<Float>(x, -y, -d, 1)
                if let screen = view.project(SIMD3(world.x, world.y, world.z)), ScanFocus.rect(in: view.bounds.size).contains(screen) {
                    dots.append(screen)
                }
            }
        }
        edgePoints = dots
    }

    private func meshSupport(in view: ARView, around center: CGPoint) -> SIMD3<Float>? {
        guard let frame = view.session.currentFrame else { return nil }
        var samples: [SIMD3<Float>] = []
        for offset in [CGPoint(x: -0.28, y: -0.15), CGPoint(x: 0.28, y: -0.15),
                       CGPoint(x: -0.28, y: 0.18), CGPoint(x: 0.28, y: 0.18),
                       CGPoint(x: 0, y: 0.25), CGPoint(x: 0, y: -0.25)] {
            let screen = CGPoint(x: center.x + offset.x * view.bounds.width,
                                 y: center.y + offset.y * view.bounds.height)
            guard view.bounds.contains(screen),
                  let hit = view.raycast(from: screen, allowing: .estimatedPlane, alignment: .horizontal).first else { continue }
            let p = hit.worldTransform.columns.3
            guard p.y < frame.camera.transform.columns.3.y - 0.15,
                  simd_distance(p, frame.camera.transform.columns.3) < MeasurementPolicy.maximumDepthM else { continue }
            samples.append(SIMD3(p.x, p.y, p.z))
        }
        // Require a broad, level patch, not one guessed hit or the object's narrow top.
        let groups = samples.map { sample in samples.filter { abs($0.y - sample.y) < 0.008 } }
        guard let group = groups.max(by: { $0.count < $1.count }), group.count >= 4,
              let first = group.first,
              group.contains(where: { simd_distance($0, first) > 0.20 }) else { return nil }
        return group.reduce(SIMD3<Float>.zero, +) / Float(group.count)
    }

    private func updateObjectBoundary() {
        guard stage != .result, !measurementLocked, !failed, let view, let frame = view.session.currentFrame,
              case .normal = frame.camera.trackingState else { return }
        if frame.timestamp - lastObjectTime > 1.5 { objectBoundary = [] }
        guard !outlining, frame.timestamp - lastOutlineTime > 0.6 else { return }
        outlining = true
        identifyingObject = true
        lastOutlineTime = frame.timestamp
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { outlining = false; identifyingObject = false; return }
        let transform = frame.displayTransform(for: orientation, viewportSize: size)
        let screen = lockedTarget.flatMap { view.project($0) }.map {
            CGPoint(x: $0.x / size.width, y: $0.y / size.height)
        } ?? tappedPoint ?? CGPoint(x: 0.5, y: 0.5)
        let work = ObjectOutlineFrame(frame: frame, imageTarget: screen.applying(transform.inverted()),
                                      improvedSupport: UserDefaults.standard.bool(forKey: "scanner.improvedSupport"))
        let token = generation
        let targetToken = measurementID
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { work.detect() }.value
            guard let self else { return }
            self.outlining = false
            self.identifyingObject = false
            guard self.generation == token, self.measurementID == targetToken, !self.measurementLocked else { return }
            guard let result else { self.objectBoundary = []; self.lastObjectTime = -1; self.depthSupport = nil; return }
            // This contour belongs to the captured frame, so expire it rather than
            // leaving an old screen-space outline attached to a moving camera.
            guard let now = self.view?.session.currentFrame,
                  now.timestamp - frame.timestamp < 1.5 else { self.objectBoundary = []; return }
            guard self.stage != .result else { self.objectBoundary = []; return }
            self.objectBoundary = result.edgeSegments.map {
                let point = $0.applying(transform)
                return CGPoint(x: point.x * size.width, y: point.y * size.height)
            }
            self.depthSupport = result.supportOrigin
            self.lastObjectTime = frame.timestamp
        }
    }

    private func mappedSupport(in view: ARView, at point: CGPoint) -> ARPlaneAnchor? {
        guard let frame = view.session.currentFrame, let ray = view.ray(through: point),
              abs(ray.direction.y) > 0.05 else { return nil }
        let candidates = frame.anchors.compactMap { $0 as? ARPlaneAnchor }.filter { plane in
            guard plane.alignment == .horizontal,
                  plane.extent.x * plane.extent.z >= 0.06,
                  plane.classification == .table || plane.classification == .floor || plane.classification == .none else { return false }
            let center = plane.transform * SIMD4<Float>(plane.center.x, plane.center.y, plane.center.z, 1)
            guard center.y < ray.origin.y - 0.15 else { return false }
            let distance = (center.y - ray.origin.y) / ray.direction.y
            guard distance > 0.1, distance < MeasurementPolicy.maximumDepthM else { return false }
            let intersection = ray.origin + distance * ray.direction
            let local = simd_inverse(plane.transform) * SIMD4<Float>(intersection.x, intersection.y, intersection.z, 1)
            // Bound extrapolation to a small margin around the measured extent.
            return abs(local.x - plane.center.x) <= plane.extent.x / 2 + 0.05
                && abs(local.z - plane.center.z) <= plane.extent.z / 2 + 0.05
        }
        return candidates.first(where: { $0.identifier == stableSurfaceID })
            ?? candidates.first(where: { $0.classification == .table })
            ?? candidates.max(by: { $0.transform.columns.3.y < $1.transform.columns.3.y })
    }

    func advance() {
        updateAim()
        guard ready, let candidate else { return }
        if stage == .surface {
            support = SurfacePlane(origin: candidate, normal: [0, 1, 0])
            stage = .object
            ready = false
        } else if stage == .object, let support {
            reading = nil
            progress = 0
            stage = .measuring
            measuringSince = Date()
            ready = false
            message = "Measuring the object… Keep its top and sides visible."
            beginMeasurement(at: candidate, normal: support.normal)
        }
    }

    private func apply(_ update: FrameUpdate) {
        guard !suspended else { return }
        if case .failed = update.state {
            stop()
            reading = nil
            progress = 0
            outline?.removeFromParent()
            outline = nil
            failed = true
            ready = false
            message = "Camera session interrupted. Reset to scan again."
            return
        }
        guard !measurementLocked, (stage == .measuring || stage == .result), update.measurementID == measurementID else { return }
        switch update.state {
        case .measuring(let smoothed, let footprint, let quality):
            // Keep size, centre and orientation from one coherent observation.
            let d = footprint.dimensions
            let dimensions = Dimensions(length: d.length, width: d.width, height: d.height)
            guard dimensions.valid else { return }
            reading = dimensions
            progress = smoothed.stabilityProgress
            self.quality = quality.rawValue.capitalized
            // A valid depth measurement is immediately usable. Stability is not a UI gate.
            resultFootprint = footprint
            stage = .result
            objectBoundary = []
            edgePoints = []
            draw(footprint)
            // Freeze the accepted dimensions and world anchor while camera tracking continues.
            lockMeasurement()
        case .measuringWithoutReading:
            if reading != nil {
                message = update.guidance?.message ?? "Last estimate shown. Check the box covers your whole item."
                return
            }
            resultFootprint = nil
            progress = 0
            reading = nil
            outline?.removeFromParent()
            outline = nil
            message = update.guidance?.message ?? "Object found. Gathering depth measurements…"
        default: break
        }
    }

    func lockMeasurement() {
        objectBoundary = []
        measurementLocked = true
        processor?.stopMeasuring()
        message = "Adjust the box to cover your item, then save."
    }

    func adjust(to dimensions: Dimensions) {
        guard dimensions.valid else { return }
        lockMeasurement()
        reading = dimensions
        if let resultFootprint { draw(resultFootprint) }
    }

    func refreshTint() {
        if stage == .result { lockMeasurement() }
    }

    @objc func moveBox(_ gesture: UIPanGestureRecognizer) {
        guard stage == .result, let view, let outline, let resultFootprint else { return }
        if gesture.state == .began { lockMeasurement() }
        if let position = dragState.position(for: gesture, in: view, current: outline.position(relativeTo: nil)) {
            placementOffset = position - resultFootprint.center
            outline.setPosition(position, relativeTo: nil)
        }
    }

    private func draw(_ footprint: ItemFootprint) {
        guard let view else { return }
        outline?.removeFromParent()
        let anchor = AnchorEntity(world: footprint.center + placementOffset)
        let box = Entity()
        // Construct a right-handed orientation; the footprint's width sign does not affect size.
        box.orientation = simd_quatf(simd_float3x3(
            footprint.lengthDirection, footprint.upDirection,
            simd_cross(footprint.lengthDirection, footprint.upDirection)
        ))
        let dimensions = reading ?? Dimensions(length: footprint.dimensions.length,
                                               width: footprint.dimensions.width, height: footprint.dimensions.height)
        box.addChild(makePackagingVolume(dimensions: dimensions, carrier: carrier))
        anchor.addChild(box)
        view.scene.addAnchor(anchor)
        outline = anchor
    }
}
#endif
