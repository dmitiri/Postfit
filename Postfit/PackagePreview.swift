import SwiftUI
#if os(iOS)
import ARKit
import RealityKit
import AVFoundation

struct PackagePreview: View {
    let package: PackageOption
    @Environment(\.dismiss) private var dismiss
    @State private var allowed = false
    @State private var checked = false
    @State private var reset = UUID()
    @State private var message = "Move your phone slowly to find a table or floor. Tap to place the box."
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

/// A drag translates from a fixed starting pose, avoiding distant ground-ray intersections.
@MainActor struct BoxDragState {
    private var origin: SIMD3<Float>?
    private var right = SIMD3<Float>(1, 0, 0)
    private var forward = SIMD3<Float>(0, 0, -1)
    private var scale: Float = 0.001

    mutating func position(for gesture: UIPanGestureRecognizer, in view: ARView,
                           current: SIMD3<Float>) -> SIMD3<Float>? {
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            origin = nil
            return nil
        }
        guard let frame = view.session.currentFrame, case .normal = frame.camera.trackingState else {
            origin = nil
            return nil
        }
        if gesture.state == .began {
            origin = current
            let camera = frame.camera.transform
            let axis = SIMD3<Float>(camera.columns.0.x, 0, camera.columns.0.z)
            guard simd_length(axis) > 0.1 else { origin = nil; return nil }
            right = simd_normalize(axis)
            forward = simd_cross(SIMD3<Float>(0, 1, 0), right)
            let eye = SIMD3<Float>(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
            let depth = min(2, max(0.2, simd_distance(eye, current)))
            scale = depth / Float(max(view.bounds.width, 1))
            gesture.setTranslation(.zero, in: view)
        }
        guard let origin else { return nil }
        let translation = gesture.translation(in: view)
        var offset = right * Float(translation.x) * scale - forward * Float(translation.y) * scale
        let distance = simd_length(offset)
        guard distance.isFinite else { return nil }
        if distance > 0.75 { offset *= 0.75 / distance }
        return origin + offset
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
        return view
    }
    func updateUIView(_ uiView: ARView, context: Context) {
        if let placementRequest, context.coordinator.placementRequest != placementRequest {
            context.coordinator.placementRequest = placementRequest
            context.coordinator.pendingPlacement = true
        }
        if context.coordinator.dimensions != dimensions || context.coordinator.carrier != carrier {
            context.coordinator.carrier = carrier
            context.coordinator.dimensions = dimensions
            context.coordinator.rebuildBox()
        }
        // The frame delegate retries while AR is still finding the floor.
        context.coordinator.placeAutomatically()
    }
    static func dismantleUIView(_ uiView: ARView, coordinator: Coordinator) { uiView.session.pause(); uiView.session.delegate = nil }
    @MainActor final class Coordinator: NSObject, ARSessionDelegate, UIGestureRecognizerDelegate {
        weak var view: ARView?
        var box: Entity?
        var rotation: Float = 0
        var anchor: AnchorEntity?
        var dragState = BoxDragState()
        var placementHeight: Float?
        var placementRequest: UUID?
        var pendingPlacement = false
        var lastPlacementAttempt: TimeInterval = 0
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
            pendingPlacement = false
            view.scene.anchors.removeAll()
            // Keep the preview level even when an estimated surface is slightly tilted.
            let anchor = AnchorEntity(world: SIMD3<Float>(p.x, p.y, p.z))
            self.anchor = anchor
            placementHeight = p.y
            view.scene.addAnchor(anchor)
            // Align the long edge with the camera's horizontal direction at placement.
            // Keep this orientation when changing sizes so comparisons stay in the same pose.
            if let camera = view.session.currentFrame?.camera.transform {
                let right = camera.columns.0
                if right.x * right.x + right.z * right.z > 0.001 {
                    rotation = atan2(-right.z, right.x)
                }
            }
            rebuildBox()
            message.wrappedValue = ""
        }

        func placeAutomatically() {
            guard pendingPlacement, let view,
                  let frame = view.session.currentFrame,
                  case .normal = frame.camera.trackingState,
                  view.bounds.width > 0, view.bounds.height > 0 else { return }
            guard frame.timestamp - lastPlacementAttempt > 0.15 else { return }
            lastPlacementAttempt = frame.timestamp
            let camera = frame.camera.transform.columns.3
            // Raycast into the lower camera view, favoring classified floors.
            // Never guess a floor height: wait for measured horizontal geometry.
            var candidates: [ARRaycastResult] = []
            for fraction in [0.6, 0.75, 0.9] {
                let point = CGPoint(x: view.bounds.midX, y: view.bounds.height * fraction)
                candidates += view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal)
            }
            candidates = candidates.filter { hit in
                let position = hit.worldTransform.columns.3
                let distance = simd_distance(camera, position)
                guard position.y < camera.y - 0.3, distance > 0.1, distance < 4 else { return false }
                guard let plane = hit.anchor as? ARPlaneAnchor else { return false }
                return plane.classification == .floor || plane.classification == .none
            }
            let hit = candidates.first { ($0.anchor as? ARPlaneAnchor)?.classification == .floor }
                ?? candidates.min { $0.worldTransform.columns.3.y < $1.worldTransform.columns.3.y }
            if let hit {
                place(at: hit.worldTransform.columns.3)
            } else if message.wrappedValue != "Point your camera at the floor to place the box." {
                message.wrappedValue = "Point your camera at the floor to place the box."
            }
        }

        nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
            Task { @MainActor [weak self] in
                self?.placeAutomatically()
            }
        }

        func rebuildBox() {
            guard let anchor else { return }
            box?.removeFromParent()
            let x = Float(dimensions.length / 100), y = Float(dimensions.height / 100), z = Float(dimensions.width / 100)
            let box = Entity()
            self.box = box
            box.orientation = simd_quatf(angle: rotation, axis: [0,1,0])
            anchor.addChild(box)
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
            guard let view, let anchor else { return }
            if let position = dragState.position(for: gesture, in: view, current: anchor.position(relativeTo: nil)) {
                anchor.setPosition(position, relativeTo: nil)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        /// Inside a scrolling page, a one-finger drag only moves the box when it starts on the box;
        /// any other swipe falls through to the page. Full-screen previews keep dragging anywhere.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UIPanGestureRecognizer, let view, isInsideScrollView(view) else { return true }
            guard let box, let hit = view.entity(at: gestureRecognizer.location(in: view)) else { return false }
            var entity: Entity? = hit
            while let current = entity {
                if current === box { return true }
                entity = current.parent
            }
            return false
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
            let normal: Bool
            switch camera.trackingState { case .normal: normal = true; default: normal = false }
            Task { @MainActor in
                if !normal { self.message.wrappedValue = "Tracking is limited. Move slowly in good light over a textured surface." }
                else { self.message.wrappedValue = self.pendingPlacement ? "Point your camera at the floor to place the box." : (self.anchor == nil ? "Tap the table to place a preview." : "") }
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
