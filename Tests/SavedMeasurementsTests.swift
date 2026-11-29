import Foundation
@main struct SavedTests {
    @MainActor static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "measurements.json")
        let store = SavedMeasurements(url: url)
        let d = Dimensions(length: 12, width: 8, height: 4)
        precondition(!store.save(name: " ", dimensions: d, padding: 1))
        precondition(!store.save(name: "Bad", dimensions: d, padding: -1))
        precondition(store.save(name: "  Mug  ", dimensions: d, padding: 0.5))
        let loaded = SavedMeasurements(url: url)
        precondition(loaded.items.count == 1 && loaded.items[0].name == "Mug")
        precondition(loaded.items[0].dimensions == d && loaded.items[0].padding == 0.5)
        loaded.delete(loaded.items[0])
        precondition(SavedMeasurements(url: url).items.isEmpty)
        print("PASS: saved measurement validation, persistence, restore and deletion")
    }
}
