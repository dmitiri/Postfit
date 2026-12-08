import SwiftUI
#if os(iOS)
import ARKit
import RealityKit
import AVFoundation
import os

struct PackagePreview: View {
    let package: PackageOption
    @Environment(\.dismiss) private var dismiss
    @State private var allowed = false
    @State private var checked = false
    @State private var reset = UUID()
    @State private var message = "Tap a table or floor to place the box."
    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if allowed && ARWorldTrackingConfiguration.isSupported {
                    BoxARView(dimensions: package.dimensions, message: $message).id(reset).ignoresSafeArea(edges: .bottom)
                } else {
                    ContentUnavailableView("AR preview", systemImage: "arkit", description: Text(!ARWorldTrackingConfiguration.isSupported ? "Use a compatible iPhone to place this box in your room. Dimensions remain available below." : checked ? "Allow camera access in Settings to preview packaging." : "Checking camera access…"))
                }
                VStack(spacing: 10) {
                    Text(package.dimensions.label).font(.headline)
                    Text(package.sourceURL.isEmpty ? "Rectangular size guide · approximate overlay" : "Published package size · approximate overlay").font(.caption)
                    if allowed && !message.isEmpty { Text(message).font(.callout) }
                    if allowed && ARWorldTrackingConfiguration.isSupported {
                        Text("One finger to move · two fingers to rotate · actual package size").font(.caption)
                        Button("Reset placement") { reset = UUID() }.buttonStyle(DarkActionButtonStyle())
                    } else if checked && ARWorldTrackingConfiguration.isSupported {
                        Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    }
                }.padding().frame(maxWidth: .infinity).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20)).padding()
            }
            .navigationTitle(package.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                guard ARWorldTrackingConfiguration.isSupported else { checked = true; return }
                allowed = await AVCaptureDevice.requestAccess(for: .video)
                checked = true
            }
        }
    }
}
@MainActor func makePackagingVolume(dimensions: Dimensions, carrier: ShippingCarrier) -> Entity {
    let group = Entity()
    let x = Float(dimensions.length / 100), y = Float(dimensions.height / 100), z = Float(dimensions.width / 100)
    // One continuous translucent volume avoids the stacked-layer artifacts.
    var fill = UnlitMaterial(color: UIColor(red: 70 / 255, green: 203 / 255, blue: 1, alpha: 1))
    fill.blending = .transparent(opacity: .init(floatLiteral: 0.18))
    let volume = ModelEntity(mesh: .generateBox(size: [x, y, z]), materials: [fill])
    volume.position.y = y / 2
    group.addChild(volume)
    let edge = UnlitMaterial(color: UIColor(red: 0.12, green: 0.35, blue: 0.53, alpha: 1))
    let thickness = min(0.002, min(x, min(y, z)) * 0.15)
    func bar(size: SIMD3<Float>, position: SIMD3<Float>) {
        let line = ModelEntity(mesh: .generateBox(size: size), materials: [edge])
        line.position = position
        group.addChild(line)
    }
    for h in [Float(0), y] {
        for depth in [-z / 2, z / 2] { bar(size: [x, thickness, thickness], position: [0, h, depth]) }
        for side in [-x / 2, x / 2] { bar(size: [thickness, thickness, z], position: [side, h, 0]) }
    }
    for side in [-x / 2, x / 2] {
        for depth in [-z / 2, z / 2] { bar(size: [thickness, y, thickness], position: [side, y / 2, depth]) }
    }
    return group
}

/// Moves a placed box so it stays under the finger, using only where RealityKit draws it.
///
/// Every step compares screen positions from `ARView.project`, which is exactly where the box
/// appears, so there's no camera-axis or coordinate-space conversion that could send it the wrong
/// way. The box slides across its own level plane in small capped steps from where it already is,
/// and never more than `BoxPlaneSolver.maximumDistance` from the camera, so it can't run away.
@MainActor struct BoxDragState {
    /// Box's on-screen position minus the finger's, captured when the drag starts.
    private var screenOffset: CGPoint?

    mutating func position(for gesture: UIPanGestureRecognizer, in view: ARView,
                           current: SIMD3<Float>) -> SIMD3<Float>? {
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            screenOffset = nil
            return nil
        }
        let finger = gesture.location(in: view)
        guard let offset = screenOffset, gesture.state != .began else {
            if let box = view.project(current) {
                screenOffset = CGPoint(x: box.x - finger.x, y: box.y - finger.y)
            }
            return nil
        }
        let goal = CGPoint(x: finger.x + offset.x, y: finger.y + offset.y)
        return BoxPlaneSolver.position(projectingTo: goal, from: current, in: view)
    }
}

/// Screen-to-plane maths built only on `ARView.project`.
@MainActor enum BoxPlaneSolver {
    static let maximumDistance: Float = 3
    private static let nudge: Float = 0.01
    private static let logger = Logger(subsystem: "com.riodonald.postfit", category: "BoxDrag")

    /// How the box's screen position changes per metre moved along world x and z at `point`.
    private static func jacobian(at point: SIMD3<Float>, in view: ARView) -> (origin: CGPoint, a: Double, b: Double, c: Double, d: Double)? {
        guard let origin = view.project(point),
              let alongX = view.project(point + SIMD3(nudge, 0, 0)),
              let alongZ = view.project(point + SIMD3(0, 0, nudge)) else { return nil }
        let scale = Double(nudge)
        return (origin, Double(alongX.x - origin.x) / scale, Double(alongZ.x - origin.x) / scale,
                Double(alongX.y - origin.y) / scale, Double(alongZ.y - origin.y) / scale)
    }

    /// The point on `start`'s level plane that appears at `goal`, reached in small steps.
    static func position(projectingTo goal: CGPoint, from start: SIMD3<Float>, in view: ARView) -> SIMD3<Float>? {
        var point = start
        for _ in 0..<5 {
            guard let j = jacobian(at: point, in: view) else { return nil }
            let ex = Double(goal.x - j.origin.x), ey = Double(goal.y - j.origin.y)
            if ex * ex + ey * ey < 0.25 { break }
            let determinant = j.a * j.d - j.b * j.c
            guard abs(determinant) > 1e-6 else { return nil }
            var step = SIMD2(Float((j.d * ex - j.b * ey) / determinant), Float((-j.c * ex + j.a * ey) / determinant))
            // Near the horizon a pixel covers metres; small steps keep it from overshooting.
            let length = simd_length(step)
            guard length.isFinite else { return nil }
            if length > 0.15 { step *= 0.15 / length }
            point.x += step.x
            point.z += step.y
        }
        let eye = view.cameraTransform.translation
        guard simd_distance(point, eye) < maximumDistance else {
            logger.debug("Drag stopped: target \(simd_distance(point, eye)) m from camera")
            return nil
        }
        return point
    }

    /// The level direction that moves left-to-right on screen at `point`, as a yaw angle.
    static func screenRightYaw(at point: SIMD3<Float>, in view: ARView) -> Float? {
        guard let j = jacobian(at: point, in: view) else { return nil }
        let determinant = j.a * j.d - j.b * j.c
        guard abs(determinant) > 1e-6 else { return nil }
        let x = Float(j.d / determinant), z = Float(-j.c / determinant)
        return atan2(-z, x)
    }
}

struct BoxARView: UIViewRepresentable {
    let dimensions: Dimensions
    @Binding var message: String
    var placementRequest: UUID? = nil
    var carrier: ShippingCarrier = .canadaPost
    func makeCoordinator() -> Coordinator { Coordinator(dimensions: dimensions, message: $message, carrier: carrier) }
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RealityKit draws a grounding shadow on the detected surface, over the camera image. It covers
        // real items sitting there and flickers as the surface estimate updates, so keep it off.
        view.renderOptions.insert(.disableGroundingShadows)
        context.coordinator.view = view
        view.session.delegate = context.coordinator
        view.session.run(SurfaceTracking.configuration(horizontalOnly: true))
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.place(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.move(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        let twist = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.rotate(_:)))
        pan.delegate = context.coordinator
        twist.delegate = context.coordinator
        tap.require(toFail: pan)
        tap.require(toFail: twist)
        for gesture in [tap, pan, twist] { view.addGestureRecognizer(gesture) }
        Task { @MainActor in
            context.coordinator.message.wrappedValue = "Tap a table or floor to place the box."
        }
        return view
    }
    func updateUIView(_ uiView: ARView, context: Context) {
        if let placementRequest, context.coordinator.placementRequest != placementRequest {
            context.coordinator.placementRequest = placementRequest
            context.coordinator.resetPlacement()
        }
        if context.coordinator.dimensions != dimensions || context.coordinator.carrier != carrier {
            context.coordinator.carrier = carrier
            context.coordinator.dimensions = dimensions
            context.coordinator.rebuildBox()
        }
    }
    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) { uiView.session.pause(); uiView.session.delegate = nil }
    @MainActor final class Coordinator: NSObject, ARSessionDelegate, UIGestureRecognizerDelegate {
        weak var view: ARView?
        var box: Entity?
        var rotation: Float = 0
        /// Pinned at the world origin. Moving an `AnchorEntity(world:)` with `setPosition` stacks the new
        /// position on top of its fixed anchoring point, so the box sank further on every drag update.
        var anchor: AnchorEntity?
        /// The entity that's actually moved: a plain child of the anchor, so positions mean what they say.
        var placement: Entity?
        var dragState = BoxDragState()
        var placementHeight: Float?
        var placementRequest: UUID?
        var dimensions: Dimensions
        var carrier: ShippingCarrier
        var message: Binding<String>
        init(dimensions: Dimensions, message: Binding<String>, carrier: ShippingCarrier) { self.dimensions = dimensions; self.message = message; self.carrier = carrier }
        @objc func place(_ gesture: UITapGestureRecognizer) {
            guard anchor == nil else { return }
            guard let view, let hit = SurfaceTracking.hit(in: view, at: gesture.location(in: view), alignment: .horizontal) else {
                message.wrappedValue = "No surface found yet. Move slowly over a well-lit table, then tap again."
                return
            }
            place(at: hit.worldTransform.columns.3)
        }

        private func place(at p: SIMD4<Float>) {
            guard let view else { return }
            view.scene.anchors.removeAll()
            // Keep the preview level even when an estimated surface is slightly tilted.
            let anchor = AnchorEntity(world: .zero)
            let placement = Entity()
            placement.position = SIMD3<Float>(p.x, p.y, p.z)
            anchor.addChild(placement)
            self.anchor = anchor
            self.placement = placement
            placementHeight = p.y
            view.scene.addAnchor(anchor)
            // Align the long edge with the screen's left-to-right direction on the surface.
            // Keep this orientation when changing sizes so comparisons stay in the same pose.
            if let yaw = BoxPlaneSolver.screenRightYaw(at: SIMD3(p.x, p.y, p.z), in: view) { rotation = yaw }
            rebuildBox()
            message.wrappedValue = ""
        }

        func resetPlacement() {
            anchor?.removeFromParent()
            anchor = nil
            placement = nil
            box = nil
            placementHeight = nil
            dragState = BoxDragState()
            Task { @MainActor [weak self] in
                self?.message.wrappedValue = "Tap a table or floor to place the box."
            }
        }

        func rebuildBox() {
            guard let placement else { return }
            box?.removeFromParent()
            let x = Float(dimensions.length / 100), y = Float(dimensions.height / 100), z = Float(dimensions.width / 100)
            let box = Entity()
            self.box = box
            box.orientation = simd_quatf(angle: rotation, axis: [0,1,0])
            placement.addChild(box)
            box.addChild(makePackagingVolume(dimensions: dimensions, carrier: carrier))
            // Lets a touch be hit-tested against the box, so embedded previews only drag when it's touched.
            box.generateCollisionShapes(recursive: true)
        }
        @objc func rotate(_ gesture: UIRotationGestureRecognizer) {
            guard let box, let view, let frame = view.session.currentFrame,
                  case .normal = frame.camera.trackingState else { return }
            rotation -= Float(gesture.rotation)
            box.orientation = simd_quatf(angle: rotation, axis: [0,1,0])
            gesture.rotation = 0
        }
        @objc func move(_ gesture: UIPanGestureRecognizer) {
            guard let view, let placement else { return }
            if let position = dragState.position(for: gesture, in: view, current: placement.position(relativeTo: nil)) {
                placement.setPosition(position, relativeTo: nil)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        /// Inside a scrolling page, a one-finger drag only moves the box when it starts on the box;
        /// any other swipe falls through to the page. Full-screen previews keep dragging anywhere.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UIPanGestureRecognizer, let view, isInsideScrollView(view) else { return true }
            guard let box, let placement else { return false }
            let location = gestureRecognizer.location(in: view)
            if let hit = view.entity(at: location) {
                var entity: Entity? = hit
                while let current = entity {
                    if current === box { return true }
                    entity = current.parent
                }
            }
            // Small or distant boxes are hard to hit exactly, so a touch near the box counts too.
            guard let center = view.project(placement.position(relativeTo: nil)) else { return false }
            return hypot(location.x - center.x, location.y - center.y) < 80
        }

        private func isInsideScrollView(_ view: UIView) -> Bool {
            var ancestor = view.superview
            while let current = ancestor {
                if current is UIScrollView { return true }
                ancestor = current.superview
            }
            return false
        }
        nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
            Task { @MainActor in self.message.wrappedValue = "AR interrupted. Reset placement to retry." }
        }
        nonisolated func sessionWasInterrupted(_ session: ARSession) {
            Task { @MainActor in self.message.wrappedValue = "Camera session interrupted. Reset placement when you return." }
        }
        nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
            Task { @MainActor in
                self.message.wrappedValue = self.anchor == nil ? "Tap a table or floor to place the box." : ""
            }
        }
    }
}
#else
struct PackagePreview: View {
    let package: PackageOption
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 20) {
            Text(package.name).font(.title)
            Text(package.dimensions.label)
            Text("Run Postfit on an iPhone for the AR camera overlay.")
            Button("Done") { dismiss() }
        }.padding(40)
    }
}
#endif
