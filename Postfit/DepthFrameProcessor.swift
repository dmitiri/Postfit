#if os(iOS)
import ARKit
import Foundation
import os

/// What one analysed frame tells the scanner.
nonisolated struct FrameUpdate: Sendable {
    let analysis: FrameAnalysis
    /// Tracking or lighting trouble, which takes priority over anything the frame says.
    let environment: ScanGuidance?
    let measurementID: UUID?
}

/// Receives ARKit frames and analyses one at a time away from the interface.
///
/// ARKit delivers frames on `queue`. Analysis (LiDAR, Vision and geometry) runs on a separate
/// worker queue so frame delivery never waits on it; frames that arrive while it's busy are skipped
/// rather than retained, which keeps ARKit from running out of frame buffers.
nonisolated final class DepthFrameProcessor: NSObject, ARSessionDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.riodonald.postfit.frames", qos: .userInitiated)
    private let worker = DispatchQueue(label: "com.riodonald.postfit.analysis", qos: .userInitiated)
    /// Assigned once, before the session starts.
    var onUpdate: (@Sendable (FrameUpdate) -> Void)?

    private enum Mode {
        case idle
        /// Looking for an item at a fixed point in the camera image.
        case aiming(target: CGPoint)
        /// Following a chosen item through a world point inside it.
        case measuring(anchor: SIMD3<Float>, surfaceY: Float, id: UUID)
    }

    /// Everything below is touched only on `queue`.
    private var mode = Mode.idle
    private var busy = false
    private var lastAnalysis: TimeInterval = 0
    private let logger = Logger(subsystem: "com.riodonald.postfit", category: "Scanning")

    func aim(at target: CGPoint) {
        queue.async { self.mode = .aiming(target: target) }
    }

    func measure(anchor: SIMD3<Float>, surfaceY: Float, id: UUID) {
        queue.async { self.mode = .measuring(anchor: anchor, surfaceY: surfaceY, id: id) }
    }

    func stop() {
        queue.async { self.mode = .idle }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !busy, frame.timestamp - lastAnalysis >= interval else { return }
        let target: CGPoint?, anchor: SIMD3<Float>?, surface: Float?, id: UUID?
        switch mode {
        case .idle: return
        case .aiming(let point): (target, anchor, surface, id) = (point, nil, nil, nil)
        case .measuring(let point, let surfaceY, let measurementID): (target, anchor, surface, id) = (nil, point, surfaceY, measurementID)
        }
        busy = true
        lastAnalysis = frame.timestamp
        let environment = Self.environmentGuidance(for: frame)
        worker.async {
            let analysis: FrameAnalysis = environment == nil
                ? ScanFrameAnalyzer.analyze(frame: frame, target: target, anchor: anchor, surfaceY: surface)
                : .problem(.noDepth)
            self.queue.async {
                self.busy = false
                // Follow the item: the next frame looks where this one found it.
                if case .measuring(_, _, let current) = self.mode, current == id,
                   case .measured(let measurement) = analysis {
                    self.mode = .measuring(anchor: measurement.anchor, surfaceY: measurement.surfaceY, id: current)
                }
                self.onUpdate?(FrameUpdate(analysis: analysis, environment: environment, measurementID: id))
            }
        }
    }

    /// Measuring runs about four times a second; aiming only needs to find the item, so a little slower.
    private var interval: TimeInterval {
        if case .measuring = mode { return 0.22 }
        return 0.35
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        logger.error("AR session failed: \(error.localizedDescription, privacy: .public)")
        mode = .idle
        onUpdate?(FrameUpdate(analysis: .problem(.noDepth), environment: .failed, measurementID: nil))
    }

    func sessionWasInterrupted(_ session: ARSession) {
        mode = .idle
        onUpdate?(FrameUpdate(analysis: .problem(.noDepth), environment: .failed, measurementID: nil))
    }

    private static func environmentGuidance(for frame: ARFrame) -> ScanGuidance? {
        switch frame.camera.trackingState {
        case .normal: break
        case .notAvailable: return .moveSlowly
        case .limited(let reason):
            switch reason {
            case .excessiveMotion: return .moveSlowly
            case .insufficientFeatures: return .addTexture
            case .relocalizing: return .resumingTracking
            case .initializing: return .initializing
            @unknown default: return .moveSlowly
            }
        }
        if let ambient = frame.lightEstimate?.ambientIntensity, ambient < 250 { return .moreLight }
        return nil
    }
}
#endif
