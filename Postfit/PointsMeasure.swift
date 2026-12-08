import SwiftUI
#if os(iOS)
import ARKit
import RealityKit
import AVFoundation
import Observation

@MainActor @Observable final class PointsMeasurement {
    var points: [SIMD3<Float>] = []
    var message = ""
    var target: SIMD3<Float>?
    var screenPoints: [CGPoint] = []
    var screenTarget: CGPoint?
    var liveDistance: Double? {
        guard let start = points.last, let target, points.count < 4 else { return nil }
        return Double(simd_distance(start, target)) * 100
    }
    weak var view: ARView?
    private var markers: [AnchorEntity] = []
    var dimensions: Dimensions? {
        guard points.count == 4 else { return nil }
        return Dimensions(length: Double(simd_distance(points[1], points[2])) * 100,
                          width: Double(simd_distance(points[0], points[1])) * 100,
                          height: Double(simd_distance(points[2], points[3])) * 100)
    }
    var instruction: String {
        let steps = ["1 · Aim at the first top corner", "2 · Follow the width to the next corner",
                     "3 · Follow the length to the next corner", "4 · Follow the height to the bottom corner"]
        return points.count < 4 ? steps[points.count] : "Measurement ready"
    }
    func updateTarget() {
        guard let view else { return }
        screenPoints = points.compactMap { view.project($0) }
        target = nil
        screenTarget = nil
        guard points.count < 4, let frame = view.session.currentFrame,
              case .normal = frame.camera.trackingState else { return }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        // Estimated-plane raycasts can intersect the LiDAR mesh on box faces,
        // rather than preferring a large desk plane behind the corner.
        let hit = view.raycast(from: center, allowing: .estimatedPlane, alignment: .any).first
            ?? SurfaceTracking.hit(in: view, at: center)
        guard let hit else { return }
        let p = hit.worldTransform.columns.3
        let camera = frame.camera.transform.columns.3
        guard simd_distance(camera, p) > 0.1, simd_distance(camera, p) < 3 else { return }
        target = SIMD3(p.x, p.y, p.z)
        screenTarget = center
    }
    func addPoint() {
        updateTarget()
        guard points.count < 4, let point = target else {
            message = "No surface at this point yet. Try a slightly different angle."
            return
        }
        if let previous = points.last, simd_distance(previous, point) < 0.001 {
            message = "Place the next point on the other corner."
            return
        }
        points.append(point)
        message = ""
        redraw()
        updateTarget()
    }
    func undo() { if !points.isEmpty { points.removeLast() }; message = ""; redraw() }
    func reset() { points = []; message = ""; redraw() }
    private func redraw() {
        markers.forEach { $0.removeFromParent() }
        markers = []
        guard let view else { return }
        if let size = dimensions, size.valid {
            let alongLength = simd_normalize(points[2] - points[1])
            let heightVector = points[2] - points[3]
            let perpendicularHeight = heightVector - alongLength * simd_dot(heightVector, alongLength)
            guard simd_length(perpendicularHeight) > 0.001 else {
                message = "Undo the last point and place it below corner 3."
                return
            }
            let up = simd_normalize(perpendicularHeight)
            let depth = simd_normalize(simd_cross(alongLength, up))
            let widthDirection = simd_dot(points[0] - points[1], depth) >= 0 ? depth : -depth
            let base = points[1] + alongLength * Float(size.length / 200)
                + widthDirection * Float(size.width / 200) - up * Float(size.height / 100)
            let anchor = AnchorEntity(world: base)
            let box = makePackagingVolume(dimensions: size, carrier: .canadaPost)
            box.orientation = simd_quatf(simd_float3x3(alongLength, up, depth))
            anchor.addChild(box)
            view.scene.addAnchor(anchor)
            markers.append(anchor)
        }
        let material = UnlitMaterial(color: .cyan)
        for (index, point) in points.enumerated() {
            let anchor = AnchorEntity(world: point)
            anchor.addChild(ModelEntity(mesh: .generateSphere(radius: 0.004), materials: [material]))
            view.scene.addAnchor(anchor)
            markers.append(anchor)
            if index > 0 {
                let delta = point - points[index - 1]
                let line = ModelEntity(mesh: .generateBox(size: [0.002, simd_length(delta), 0.002]), materials: [material])
                line.position = -delta / 2
                line.orientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(delta))
                anchor.addChild(line)
            }
        }
    }
}

struct PointsMeasure: View {
    let complete: (Dimensions) -> Void
    let enterDimensions: () -> Void
    @State private var measurement = PointsMeasurement()
    @State private var allowed = false
    var body: some View {
        ZStack {
            if allowed && ARWorldTrackingConfiguration.isSupported {
                PointsCamera(measurement: measurement)
                    .overlay {
                        GeometryReader { geometry in
                            Canvas { context, _ in
                                if let last = measurement.screenPoints.last, let end = measurement.screenTarget {
                                    var line = Path()
                                    line.move(to: last)
                                    line.addLine(to: end)
                                    context.stroke(line, with: .color(.cyan), style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
                                }
                            }
                            ForEach(Array(measurement.screenPoints.enumerated()), id: \.offset) { index, point in
                                Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                                    .frame(width: 26, height: 26).background(.blue, in: Circle())
                                    .position(point)
                            }
                            if measurement.points.count < 4 {
                                Circle().fill(measurement.target == nil ? .white : .cyan)
                                    .frame(width: 8, height: 8)
                                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                            }
                        }.allowsHitTesting(false)
                    }
                    .ignoresSafeArea()
            } else {
                ContentUnavailableView("Camera required", systemImage: "camera",
                    description: Text("Allow camera access in Settings, or enter dimensions below."))
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 12) {
                Text(measurement.instruction).font(.headline)
                if let distance = measurement.liveDistance {
                    Text("\(distance.formatted(.number.precision(.fractionLength(1)))) cm").monospacedDigit()
                }
                if !measurement.message.isEmpty { Text(measurement.message).font(.caption) }
                if let size = measurement.dimensions {
                    Text(size.label).monospacedDigit()
                    Button("Use measurement") { complete(size) }.buttonStyle(DarkActionButtonStyle())
                } else {
                    Button("Place point", systemImage: "plus") { measurement.addPoint() }
                        .buttonStyle(DarkActionButtonStyle()).disabled(!allowed)
                }
                HStack {
                    Button("Undo") { measurement.undo() }.disabled(measurement.points.isEmpty)
                    Button("Reset") { measurement.reset() }
                }.buttonStyle(DarkActionButtonStyle())
                Button("Manual", systemImage: "square.and.pencil", action: enterDimensions)
                    .buttonStyle(DarkActionButtonStyle())
            }
            .padding(16).frame(maxWidth: .infinity)
            .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22))
            .padding(8)
        }
        .task {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard allowed else { return }
            while !Task.isCancelled {
                measurement.updateTarget()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

private struct PointsCamera: UIViewRepresentable {
    let measurement: PointsMeasurement
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RealityKit draws a grounding shadow on the detected surface, over the camera image. It covers
        // real items sitting there and flickers as the surface estimate updates, so keep it off.
        view.renderOptions.insert(.disableGroundingShadows)
        measurement.view = view
        view.session.run(SurfaceTracking.configuration())
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}
#else
struct PointsMeasure: View {
    let complete: (Dimensions) -> Void
    let enterDimensions: () -> Void
    var body: some View { Button("Manual", systemImage: "square.and.pencil", action: enterDimensions) }
}
#endif
