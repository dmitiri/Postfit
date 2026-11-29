nonisolated enum ScanGuidance: Equatable, Sendable {
    case incompleteObjectDepth, objectTooCloseToSupport
    case moveSlowly, addTexture, moreLight, holdSteady, fitWholeItem
    case moveCloser, surfaceNotFound, notEnoughDepth, resumingTracking

    var message: String {
        switch self {
        case .incompleteObjectDepth: ""
        case .objectTooCloseToSupport: "Object found, but its height is unclear. Try a lower viewing angle."
        case .moveSlowly: "Move the phone slowly while tracking recovers."
        case .addTexture: "Use a textured table and avoid glare."
        case .moreLight: "Add more light to the object and table."
        case .holdSteady: "Hold steady with the whole object visible."
        case .fitWholeItem: "Keep the whole object in view, with space around it."
        case .moveCloser: "Move closer to the object."
        case .surfaceNotFound: "Scan the table slowly from side to side."
        case .notEnoughDepth: "Not enough depth detail. Move closer and try another angle."
        case .resumingTracking: "Tracking is recovering. Return to the scanned area."
        }
    }
}
