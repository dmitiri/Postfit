import Foundation
import Observation

struct SavedMeasurement: Codable, Identifiable {
    var id = UUID()
    var name: String
    var dimensions: Dimensions
    var padding: Double
    var date = Date()
}
@MainActor @Observable final class SavedMeasurements {
    private(set) var items: [SavedMeasurement] = []
    var error: String?
    private let url: URL
    init(url: URL = URL.applicationSupportDirectory.appending(path: "Postfit/measurements.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { items = try JSONDecoder().decode([SavedMeasurement].self, from: Data(contentsOf: url)) }
        catch { self.error = "Saved measurements could not be read. Your file has been kept." }
    }
    @discardableResult func save(name: String, dimensions: Dimensions, padding: Double) -> Bool {
        guard dimensions.valid, padding.isFinite, (0...100).contains(padding) else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        return persist([SavedMeasurement(name: String(clean.prefix(100)), dimensions: dimensions, padding: padding)] + items)
    }
    func delete(_ item: SavedMeasurement) { _ = persist(items.filter { $0.id != item.id }) }
    private func persist(_ next: [SavedMeasurement]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
            items = next
            error = nil
            return true
        } catch { self.error = "Could not save changes. Please try again."; return false }
    }
}
