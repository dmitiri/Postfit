#if os(iOS)
import ARKit
import RealityKit

@MainActor enum SurfaceTracking {
    static func configuration(horizontalOnly: Bool = false) -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = horizontalOnly ? [.horizontal] : [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            configuration.sceneReconstruction = .mesh
        }
        return configuration
    }

    static func hit(in view: ARView, at point: CGPoint, alignment: ARRaycastQuery.TargetAlignment = .any) -> ARRaycastResult? {
        guard let frame = view.session.currentFrame, case .normal = frame.camera.trackingState else { return nil }
        // Prefer measured plane geometry; estimated planes also intersect LiDAR meshes.
        let hit = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: alignment).first
            ?? view.raycast(from: point, allowing: .estimatedPlane, alignment: alignment).first
        guard let hit else { return nil }
        let distance = simd_distance(frame.camera.transform.columns.3, hit.worldTransform.columns.3)
        guard distance > 0.1, distance < 3 else { return nil }
        return hit
    }

    static func guidance(in view: ARView) -> String? {
        guard let frame = view.session.currentFrame else { return "Starting camera…" }
        switch frame.camera.trackingState {
        case .normal: return nil
        case .notAvailable: return "Tracking unavailable. Reset the camera or use Manual."
        case .limited(let reason):
            switch reason {
            case .excessiveMotion: return "Move your phone more slowly."
            case .insufficientFeatures: return "Aim at a well-lit, textured surface. Avoid glare and plain surfaces."
            case .relocalizing: return "Return to the area you scanned, or reset."
            default: return "Move slowly from side to side to find the surface."
            }
        }
    }
}
#endif
