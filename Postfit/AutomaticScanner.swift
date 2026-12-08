#if os(iOS)
import ARKit
import RealityKit
import Observation
import UIKit

/// Drives a LiDAR scan: find the item under the aim point, measure it over several frames,
/// and lock a steady result with a box drawn around it.
@MainActor @Observable final class AutomaticScanner {
    enum Stage {
        /// Looking for an item.
        case surface
        /// An item is outlined and about to be measured.
        case object
        /// Collecting frames until the size is steady.
        case measuring
        case result
    }

    var stage: Stage = .surface
    var message = "Point at an item on a table or the floor. Tap to choose it."
    var progress = 0.0
    var reading: Dimensions?
    /// The item was too flat for LiDAR, so its thickness is nominal.
    var flatItem = false
    var failed = false
    var carrier = ShippingCarrier.canadaPost
    /// Packaging catalog and padding per side (cm) used to choose the box drawn around the item.
    var packages: [PackageOption] = []
    var padding = 0.5
    /// Packages the scanned item fits in, best first.
    private(set) var boxOptions: [BoxRecommendation] = []
    private(set) var selectedBoxID: String?
    var recommendation: BoxRecommendation? {
        boxOptions.first { $0.id == selectedBoxID } ?? boxOptions.first
    }
    var targetPoint: CGPoint?
    /// Whether an item outline is showing; the points themselves are read every frame by the view.
    var showsOutline = false
    @ObservationIgnored private var outlinePoints: [SIMD3<Float>] = []
    @ObservationIgnored private var outlineUpdatedAt = Date.distantPast

    @ObservationIgnored weak var view: ARView?
    @ObservationIgnored private var processor: DepthFrameProcessor?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var measurementID = UUID()
    /// Where the person tapped, in normalised screen coordinates. Nil aims at the centre.
    @ObservationIgnored private var tappedPoint: CGPoint?
    @ObservationIgnored private var lastCandidate: ScanDimensions?
    @ObservationIgnored private var steadyCandidates = 0
    @ObservationIgnored private var fusion = MeasurementFusion()
    @ObservationIgnored private var measuringSince = Date()
    @ObservationIgnored private var lastMeasuredAt = Date()
    @ObservationIgnored private var resultFootprint: ItemFootprint?
    /// Pinned at the world origin; `boxHolder` is the child that's positioned and dragged.
    /// (Moving an `AnchorEntity(world:)` itself stacks positions on its anchoring point.)
    @ObservationIgnored private var boxAnchor: AnchorEntity?
    @ObservationIgnored private var boxHolder: Entity?
    @ObservationIgnored private var placementOffset = SIMD3<Float>.zero
    @ObservationIgnored private var dragState = BoxDragState()
    @ObservationIgnored private var measurementLocked = false

    static var supported: Bool {
        ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    // MARK: Session

    func start(in view: ARView) {
        self.view = view
        clearScan()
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
        view.session.delegateQueue = processor.queue
        view.session.delegate = processor
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        configuration.isAutoFocusEnabled = true
        configuration.frameSemantics = [.sceneDepth]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        view.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        aim()
    }

    func stop() {
        generation = UUID()
        processor?.stop()
        view?.session.pause()
        view?.session.delegate = nil
        processor = nil
    }

    func reset() {
        stop()
        if let view { start(in: view) }
    }

    private func clearScan() {
        boxAnchor?.removeFromParent()
        boxAnchor = nil
        boxHolder = nil
        placementOffset = .zero
        dragState = BoxDragState()
        resultFootprint = nil
        measurementLocked = false
        tappedPoint = nil
        targetPoint = nil
        clearOutline()
        reading = nil
        flatItem = false
        boxOptions = []
        selectedBoxID = nil
        progress = 0
        failed = false
        fusion = MeasurementFusion()
        lastCandidate = nil
        steadyCandidates = 0
        stage = .surface
        message = "Point at an item on a table or the floor. Tap to choose it."
    }

    // MARK: Aiming

    @objc func targetObject(_ gesture: UITapGestureRecognizer) {
        guard let view else { return }
        targetObject(at: gesture.location(in: view))
    }

    @objc func holdObject(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let view else { return }
        targetObject(at: gesture.location(in: view))
    }

    private func targetObject(at point: CGPoint) {
        guard stage != .result, !failed, let view, ScanFocus.rect(in: view.bounds.size).contains(point) else { return }
        tappedPoint = CGPoint(x: point.x / max(1, view.bounds.width), y: point.y / max(1, view.bounds.height))
        targetPoint = point
        fusion = MeasurementFusion()
        lastCandidate = nil
        steadyCandidates = 0
        progress = 0
        boxAnchor?.removeFromParent()
        boxAnchor = nil
        boxHolder = nil
        clearOutline()
        stage = .surface
        message = "Finding the item you tapped…"
        aim()
    }

    /// Called regularly by the view. Keeps the aim point current and recovers a stalled scan.
    func updateAim() {
        switch stage {
        case .surface, .object:
            aim()
        case .measuring:
            // A scan that stops producing readings goes back to looking, instead of hanging.
            if Date().timeIntervalSince(lastMeasuredAt) > 4 {
                restartAiming(message: "Lost the item. Keep it centred and in view.")
            } else if Date().timeIntervalSince(measuringSince) > 7, fusion.samples.count >= 3 {
                finish()
            }
        case .result:
            break
        }
    }

    private func aim() {
        guard let view else { return }
        let screen = tappedPoint ?? CGPoint(x: 0.5, y: 0.5)
        if tappedPoint != nil { targetPoint = CGPoint(x: screen.x * view.bounds.width, y: screen.y * view.bounds.height) }
        processor?.aim(at: imagePoint(forScreen: screen) ?? CGPoint(x: 0.5, y: 0.5))
    }

    private func restartAiming(message: String) {
        fusion = MeasurementFusion()
        lastCandidate = nil
        steadyCandidates = 0
        progress = 0
        boxAnchor?.removeFromParent()
        boxAnchor = nil
        boxHolder = nil
        clearOutline()
        stage = .surface
        self.message = message
        aim()
    }

    // MARK: Frames

    private func apply(_ update: FrameUpdate) {
        guard stage != .result, !measurementLocked else { return }
        if let environment = update.environment {
            message = environment.message
            if environment == .failed {
                failed = true
                stop()
            }
            return
        }
        switch stage {
        case .surface, .object:
            guard update.measurementID == nil else { return }
            switch update.analysis {
            case .measured(let measurement):
                setOutline(measurement.outline)
                // Two agreeing frames in a row means the aim is on one item, not passing over things.
                let size = measurement.footprint.dimensions
                if let last = lastCandidate,
                   DimensionAxis.allCases.allSatisfy({ abs(size[$0] - last[$0]) <= max(1.5, last[$0] * 0.2) }) {
                    steadyCandidates += 1
                } else {
                    steadyCandidates = 1
                }
                lastCandidate = size
                stage = .object
                message = "Item found. Hold steady…"
                if steadyCandidates >= 2 { beginMeasuring(with: measurement) }
            case .problem(let problem):
                fadeOutline()
                steadyCandidates = 0
                lastCandidate = nil
                stage = .surface
                message = problem.message
            }
        case .measuring:
            guard update.measurementID == measurementID else { return }
            switch update.analysis {
            case .measured(let measurement):
                lastMeasuredAt = Date()
                setOutline(measurement.outline)
                fusion.add(measurement)
                progress = fusion.progress
                message = "Measuring… hold steady and keep the whole item in view."
                if let estimate = fusion.estimate { draw(estimate.footprint) }
                if fusion.isSteady { finish() }
            case .problem(let problem):
                fadeOutline()
                message = problem.message
            }
        case .result:
            break
        }
    }

    private func beginMeasuring(with measurement: FrameMeasurement) {
        measurementID = UUID()
        fusion = MeasurementFusion()
        fusion.add(measurement)
        progress = fusion.progress
        measuringSince = Date()
        lastMeasuredAt = Date()
        stage = .measuring
        message = "Measuring… hold steady and keep the whole item in view."
        draw(measurement.footprint)
        processor?.measure(anchor: measurement.anchor, surfaceY: measurement.surfaceY, id: measurementID)
    }

    private func finish() {
        guard let estimate = fusion.estimate else { return }
        let size = estimate.footprint.dimensions
        // Round up to the nearest millimetre; for packing, a hair too big beats too small.
        func up(_ value: Double) -> Double { (value * 10).rounded(.up) / 10 }
        let dimensions = Dimensions(length: up(size.length), width: up(size.width), height: up(max(size.height, 0.1)))
        guard dimensions.valid else { return }
        processor?.stop()
        reading = dimensions
        flatItem = estimate.flat
        resultFootprint = estimate.footprint
        clearOutline()
        progress = 1
        stage = .result
        measurementLocked = true
        updateBoxes()
        message = estimate.flat
            ? "Flat item. LiDAR can't measure thickness this thin, so check it with a ruler."
            : fusion.isSteady
                ? "Your item fits in the box shown. Change the box or save."
                : "Best estimate. Check the box covers your item, then save."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    // MARK: Result

    func lockMeasurement() {
        measurementLocked = true
        processor?.stop()
        if stage == .result { message = "Adjust the box to cover your item, then save." }
    }

    func adjust(to dimensions: Dimensions) {
        guard dimensions.valid else { return }
        lockMeasurement()
        reading = dimensions
        updateBoxes()
    }

    /// Re-chooses packaging after the carrier, catalog or padding changes.
    func refreshTint() {
        if stage == .result { updateBoxes() }
    }

    func selectBox(_ id: String) {
        selectedBoxID = id
        if let resultFootprint { draw(resultFootprint) }
    }

    private func updateBoxes() {
        guard let reading else { return }
        boxOptions = BoxRecommendation.options(for: reading, carrier: carrier, packages: packages, padding: padding)
        if !boxOptions.contains(where: { $0.id == selectedBoxID }) { selectedBoxID = boxOptions.first?.id }
        if let resultFootprint { draw(resultFootprint) }
    }

    @objc func moveBox(_ gesture: UIPanGestureRecognizer) {
        guard stage == .result, let view, let boxHolder, let resultFootprint else { return }
        if gesture.state == .began { lockMeasurement() }
        if let position = dragState.position(for: gesture, in: view, current: boxHolder.position(relativeTo: nil)) {
            placementOffset = position - resultFootprint.center
            boxHolder.setPosition(position, relativeTo: nil)
        }
    }

    private func draw(_ footprint: ItemFootprint) {
        guard let view else { return }
        boxAnchor?.removeFromParent()
        let anchor = AnchorEntity(world: .zero)
        let holder = Entity()
        holder.position = footprint.center + placementOffset
        anchor.addChild(holder)
        let box = Entity()
        // Columns are the box's x (length), y (up) and z (width) axes; z = x × y keeps it right-handed.
        box.orientation = simd_quatf(simd_float3x3(
            footprint.lengthDirection, footprint.upDirection,
            simd_cross(footprint.lengthDirection, footprint.upDirection)))
        let size = footprint.dimensions
        let item = stage == .result ? (reading ?? Dimensions(length: size.length, width: size.width, height: size.height))
            : Dimensions(length: size.length, width: size.width, height: max(size.height, 0.1))
        if stage == .result, let recommendation {
            // The package the item fits in, centred on the item and resting on the table.
            box.addChild(makePackagingVolume(dimensions: recommendation.placed, carrier: carrier))
        } else {
            box.addChild(makePackagingVolume(dimensions: item, carrier: carrier))
        }
        holder.addChild(box)
        view.scene.addAnchor(anchor)
        boxAnchor = anchor
        boxHolder = holder
    }

    // MARK: Outline

    private func setOutline(_ points: [SIMD3<Float>]) {
        guard !points.isEmpty else { return }
        outlinePoints = points
        outlineUpdatedAt = Date()
        showsOutline = true
    }

    /// One missed frame shouldn't blink the outline; it clears only if the item stays lost.
    private func fadeOutline() {
        if Date().timeIntervalSince(outlineUpdatedAt) > 0.8 { clearOutline() }
    }

    private func clearOutline() {
        outlinePoints = []
        showsOutline = false
    }

    /// The item's outline on screen right now: its edge points projected from the current camera
    /// pose and wrapped in one smooth shape, so it stays on the item as the phone moves.
    func outlinePolygon() -> [CGPoint] {
        guard showsOutline, let view, !outlinePoints.isEmpty else { return [] }
        let projected = outlinePoints.compactMap { view.project($0) }.map { SIMD2(Float($0.x), Float($0.y)) }
        return ConvexHull.of(projected).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
    }

    // MARK: Coordinates

    private var displayTransform: CGAffineTransform? {
        guard let view, let frame = view.session.currentFrame, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        let orientation = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
        return frame.displayTransform(for: orientation, viewportSize: view.bounds.size)
    }

    /// Normalised screen point to normalised camera-image point.
    private func imagePoint(forScreen point: CGPoint) -> CGPoint? {
        displayTransform.map { point.applying($0.inverted()) }
    }
}
#endif
