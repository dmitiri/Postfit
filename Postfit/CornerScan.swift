import SwiftUI
#if os(iOS)
import ARKit
import RealityKit
import Vision
import AVFoundation
import Observation

nonisolated struct CornerDetection: Sendable {
    let outline: [CGPoint]
    let face: CornerFace?
}

nonisolated struct CornerFace: Sendable {
    let corners: [SIMD3<Float>]
    let normal: SIMD3<Float>
}

/// The immutable ARFrame is retained only for this worker's synchronous processing.
nonisolated struct CornerFrame: @unchecked Sendable {
    let frame: ARFrame
    func detect() -> CornerDetection? {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumConfidence = 0.65
        request.minimumSize = 0.12
        request.minimumAspectRatio = 0.15
        request.quadratureTolerance = 40
        do {
            try VNImageRequestHandler(cvPixelBuffer: frame.capturedImage, orientation: .up).perform([request])
        } catch { return nil }
        let rectangles = (request.results ?? []).filter { $0.boundingBox.contains(CGPoint(x: 0.5, y: 0.5)) }
            .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        var candidate: [CGPoint]?
        for rectangle in rectangles {
            let corners = [rectangle.topLeft, rectangle.topRight, rectangle.bottomRight, rectangle.bottomLeft]
                .map { CGPoint(x: $0.x, y: 1 - $0.y) }
            if candidate == nil { candidate = corners }
            if let face = resolve(corners) { return CornerDetection(outline: corners, face: face) }
        }
        return candidate.map { CornerDetection(outline: $0, face: nil) }
    }

    func resolve(_ corners: [CGPoint]) -> CornerFace? {
        guard corners.count == 4, let data = frame.sceneDepth ?? frame.smoothedSceneDepth,
              let confidence = data.confidenceMap else { return nil }
        let map = data.depthMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        CVPixelBufferLockBaseAddress(confidence, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(map, .readOnly)
            CVPixelBufferUnlockBaseAddress(confidence, .readOnly)
        }
        guard let base = CVPixelBufferGetBaseAddress(map), let cb = CVPixelBufferGetBaseAddress(confidence) else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let row = CVPixelBufferGetBytesPerRow(map), cr = CVPixelBufferGetBytesPerRow(confidence)
        let k = frame.camera.intrinsics
        let resolution = frame.camera.imageResolution
        func ray(_ p: CGPoint) -> SIMD3<Float> {
            SIMD3((Float(p.x * resolution.width) - k[2][0]) / k[0][0],
                  -(Float(p.y * resolution.height) - k[2][1]) / k[1][1], -1)
        }
        let center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        var interior: [SIMD3<Float>] = []
        for corner in corners {
            // Sample inside the face, away from mixed object/background depth at edges.
            let p = CGPoint(x: corner.x * 0.65 + center.x * 0.35, y: corner.y * 0.65 + center.y * 0.35)
            let u = Int(p.x * CGFloat(w)), v = Int(p.y * CGFloat(h))
            guard u > 1, v > 1, u < w - 2, v < h - 2 else { return nil }
            var depths: [Float] = []
            for y in (v - 1)...(v + 1) {
                for x in (u - 1)...(u + 1) {
                    let value = base.advanced(by: y * row).assumingMemoryBound(to: Float.self)[x]
                    let quality = cb.advanced(by: y * cr).assumingMemoryBound(to: UInt8.self)[x]
                    if quality >= 1, value.isFinite, value > 0.1, value < 2.5 { depths.append(value) }
                }
            }
            guard depths.count >= 5 else { return nil }
            depths.sort()
            guard let minimum = depths.first, let maximum = depths.last, maximum - minimum < 0.035 else { return nil }
            interior.append(ray(p) * depths[depths.count / 2])
        }
        let cross = simd_cross(interior[1] - interior[0], interior[3] - interior[0])
        guard simd_length(cross) > 0.0001 else { return nil }
        var normal = simd_normalize(cross)
        if simd_dot(normal, -interior[0]) < 0 { normal = -normal }
        guard abs(simd_dot(interior[2] - interior[0], normal)) < 0.012 else { return nil }
        var world: [SIMD3<Float>] = []
        for corner in corners {
            let direction = ray(corner)
            let denominator = simd_dot(direction, normal)
            guard abs(denominator) > 0.15 else { return nil }
            let distance = simd_dot(interior[0], normal) / denominator
            guard distance > 0.1, distance < 2.5 else { return nil }
            let local = direction * distance
            let p = frame.camera.transform * SIMD4<Float>(local.x, local.y, local.z, 1)
            world.append(SIMD3(p.x, p.y, p.z))
        }
        let lengths = (0..<4).map { simd_distance(world[$0], world[($0 + 1) % 4]) }
        guard lengths.allSatisfy({ $0 > 0.01 && $0 < 2 }),
              abs(lengths[0] - lengths[2]) < max(0.012, lengths[0] * 0.12),
              abs(lengths[1] - lengths[3]) < max(0.012, lengths[1] * 0.12) else { return nil }
        for i in 0..<4 {
            let a = simd_normalize(world[(i + 1) % 4] - world[i])
            let b = simd_normalize(world[(i + 3) % 4] - world[i])
            guard abs(simd_dot(a, b)) < 0.22 else { return nil }
        }
        let n = frame.camera.transform * SIMD4<Float>(normal.x, normal.y, normal.z, 0)
        return CornerFace(corners: world, normal: simd_normalize(SIMD3(n.x, n.y, n.z)))
    }
}

@MainActor @Observable final class CornerScanner {
    var face: CornerFace?
    var projected: [CGPoint] = []
    var locked = false
    var detecting = false
    var candidateOutline: [CGPoint] = []
    var dimensions: Dimensions?
    var message = "Centre the whole top face of your box."
    weak var view: ARView?
    private var box: AnchorEntity?
    private var revision = UUID()

    func detect() async {
        guard !locked, let view, let frame = view.session.currentFrame,
              case .normal = frame.camera.trackingState else { return }
        detecting = true
        defer { detecting = false }
        let token = revision
        let work = CornerFrame(frame: frame)
        let detected = await Task.detached(priority: .userInitiated) { work.detect() }.value
        guard !Task.isCancelled, token == revision, !locked else { return }
        face = detected?.face
        let orientation = view.window?.windowScene?.interfaceOrientation ?? .portrait
        let transform = frame.displayTransform(for: orientation, viewportSize: view.bounds.size)
        candidateOutline = (detected?.outline ?? []).map {
            let point = $0.applying(transform)
            return CGPoint(x: point.x * view.bounds.width, y: point.y * view.bounds.height)
        }
        message = detected == nil ? "Searching for four edges…"
            : face == nil ? "Edges found. Depth is incomplete—try a slight angle."
            : "Four corners measured. Check the outline, then capture."
        project()
    }
    func project() { projected = face?.corners.compactMap { view?.project($0) } ?? candidateOutline }
    func capture() {
        guard face != nil else { return }
        locked = true
        message = "Aim at a bottom corner directly below this face, then set height."
    }
    func moveCorner(_ index: Int, to screen: CGPoint) {
        guard let face, let view, let ray = view.ray(through: screen), dimensions == nil else { return }
        let denominator = simd_dot(ray.direction, face.normal)
        guard abs(denominator) > 0.1 else { return }
        let t = simd_dot(face.corners[0] - ray.origin, face.normal) / denominator
        guard t > 0, t < 2.5 else { return }
        var corners = face.corners
        corners[index] = ray.origin + ray.direction * t
        self.face = CornerFace(corners: corners, normal: face.normal)
        locked = true
        message = "Corners adjusted. Aim at a bottom corner and set height."
        project()
    }
    func setHeight() {
        guard let face, let view,
              let hit = SurfaceTracking.hit(in: view, at: CGPoint(x: view.bounds.midX, y: view.bounds.midY)) else {
            message = "No depth at that corner. Try a slight angle."
            return
        }
        // Edited corners still need to describe a rectangle, not an arbitrary quadrilateral.
        for i in 0..<4 {
            let a = face.corners[(i + 1) % 4] - face.corners[i]
            let b = face.corners[(i + 3) % 4] - face.corners[i]
            guard simd_length(a) > 0.01, simd_length(b) > 0.01,
                  abs(simd_dot(simd_normalize(a), simd_normalize(b))) < 0.22 else {
                message = "Adjust the corners to follow the rectangular top face."
                return
            }
        }
        let p = hit.worldTransform.columns.3
        let bottom = SIMD3<Float>(p.x, p.y, p.z)
        let height = simd_dot(face.corners[0] - bottom, face.normal)
        guard height > 0.002, height < 1.5 else { message = "Choose a point below the captured top face."; return }
        let x = simd_normalize(face.corners[1] - face.corners[0])
        let z = simd_normalize(simd_cross(x, face.normal))
        let l = (simd_distance(face.corners[0], face.corners[1]) + simd_distance(face.corners[2], face.corners[3])) / 2
        let w = (simd_distance(face.corners[1], face.corners[2]) + simd_distance(face.corners[3], face.corners[0])) / 2
        let center = face.corners.reduce(SIMD3<Float>.zero, +) / 4
        let offset = bottom - center
        guard abs(simd_dot(offset, x)) < l / 2 + 0.05,
              abs(simd_dot(offset, z)) < w / 2 + 0.05 else {
            message = "Choose a bottom corner of the same box."
            return
        }
        let size = Dimensions(length: Double(l * 100), width: Double(w * 100), height: Double(height * 100))
        guard size.valid else { return }
        dimensions = size
        box?.removeFromParent()
        let anchor = AnchorEntity(world: center - face.normal * height)
        let model = makePackagingVolume(dimensions: size, carrier: .canadaPost)
        model.orientation = simd_quatf(simd_float3x3(x, face.normal, z))
        anchor.addChild(model)
        view.scene.addAnchor(anchor)
        box = anchor
        message = "Check the box covers your item before saving."
    }
    func reset() {
        revision = UUID(); candidateOutline = []; face = nil; projected = []; locked = false; dimensions = nil
        box?.removeFromParent(); box = nil
        message = "Centre the whole top face of your box."
    }
}

struct CornerScan: View {
    let complete: (Dimensions) -> Void
    @State private var scanner = CornerScanner()
    @State private var allowed = false
    var body: some View {
        ZStack {
            if allowed && AutomaticScanner.supported {
                CornerCamera(scanner: scanner)
                    .overlay {
                        GeometryReader { geometry in
                            Canvas { context, _ in
                                guard scanner.projected.count == 4 else { return }
                                var path = Path()
                                path.move(to: scanner.projected[0])
                                scanner.projected.dropFirst().forEach { path.addLine(to: $0) }
                                path.closeSubpath()
                                context.stroke(path, with: .color(scanner.face == nil ? .orange : .cyan), lineWidth: 2)
                            }.allowsHitTesting(false)
                            ForEach(0..<scanner.projected.count, id: \.self) { index in
                                Circle().fill(scanner.face == nil ? .orange : .cyan).frame(width: 8, height: 8)
                                    .frame(width: 44, height: 44).contentShape(Circle())
                                    .position(scanner.projected[index])
                                    .gesture(DragGesture(coordinateSpace: .named("faceCamera"))
                                        .onChanged { scanner.moveCorner(index, to: $0.location) })
                                    .accessibilityLabel("Corner \(index + 1)")
                            }
                            if scanner.locked && scanner.dimensions == nil {
                                Circle().fill(.white).frame(width: 6, height: 6)
                                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                            }
                        }.coordinateSpace(name: "faceCamera")
                    }.ignoresSafeArea()
            } else {
                ContentUnavailableView("Camera and LiDAR required", systemImage: "camera",
                    description: Text("Enable camera access in Settings, or choose Points or Manual under Measure."))
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 12) {
                Text("Box Scan · Rectangular faces").font(.headline)
                if !scanner.locked {
                    HStack {
                        if scanner.detecting { ProgressView().tint(.cyan) }
                        Text(scanner.face != nil ? "Corners + depth ready" : scanner.projected.isEmpty ? "Looking for edges" : "Edges found · checking depth")
                            .font(.caption)
                    }
                }
                Text(scanner.message).font(.subheadline).multilineTextAlignment(.center)
                if let size = scanner.dimensions {
                    Text(size.label).font(.headline.monospacedDigit())
                    Button("Save") { complete(size) }.buttonStyle(DarkActionButtonStyle())
                } else if scanner.locked {
                    Button("Set height") { scanner.setHeight() }.buttonStyle(DarkActionButtonStyle())
                } else {
                    Button("Capture top face") { scanner.capture() }
                        .buttonStyle(.borderedProminent).tint(.blue).disabled(scanner.face == nil)
                }
                Button("Reset") { scanner.reset() }.buttonStyle(DarkActionButtonStyle())
            }.padding(16).frame(maxWidth: .infinity)
                .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22)).padding(8)
        }
        .task {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard allowed && AutomaticScanner.supported else { return }
            while !Task.isCancelled {
                await scanner.detect()
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        .task {
            while !Task.isCancelled {
                scanner.project()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}
private struct CornerCamera: UIViewRepresentable {
    let scanner: CornerScanner
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RealityKit draws a grounding shadow on the detected surface, over the camera image. It covers
        // real items sitting there and flickers as the surface estimate updates, so keep it off.
        view.renderOptions.insert(.disableGroundingShadows)
        scanner.view = view
        let configuration = SurfaceTracking.configuration()
        configuration.frameSemantics = [.sceneDepth]
        view.session.run(configuration)
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}
#else
struct CornerScan: View {
    let complete: (Dimensions) -> Void
    var body: some View { Text("Box Scan requires an iPhone or iPad with LiDAR.") }
}
#endif
