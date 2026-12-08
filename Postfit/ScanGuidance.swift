/// Camera tracking and lighting problems, which apply whatever the item is.
nonisolated enum ScanGuidance: Equatable, Sendable {
    case initializing, moveSlowly, addTexture, moreLight, resumingTracking, failed

    var message: String {
        switch self {
        case .initializing: "Starting camera… move the phone slowly."
        case .moveSlowly: "Move the phone more slowly."
        case .addTexture: "Point at a textured table or floor and avoid glare."
        case .moreLight: "Add more light to your item and the table."
        case .resumingTracking: "Tracking is recovering. Return to where you started."
        case .failed: "The camera was interrupted. Tap Reset to scan again."
        }
    }
}
