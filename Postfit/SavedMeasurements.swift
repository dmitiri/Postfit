import Foundation
import Observation

enum SavedMeasurementCarrier: String, CaseIterable, Codable, Identifiable {
    case canadaPost = "Canada Post"
    case purolator = "Purolator"
    case ups = "UPS"
    case custom = "Custom"

    var id: String { rawValue }
}

enum SavedShippingStatus: String, CaseIterable, Codable, Identifiable {
    case ready = "Ready for Shipping"
    case inTransit = "In Transit"
    case delivered = "Delivered"

    var id: String { rawValue }
}

struct SavedMeasurement: Codable, Identifiable {
    var id = UUID()
    var name: String
    var dimensions: Dimensions
    var padding: Double
    var date = Date()
    var carrier: SavedMeasurementCarrier?
    var isPinned: Bool?
    var estimatedWeightGrams: Double?
    var shippingStatus: SavedShippingStatus?
    var parcelService: String?

    var status: SavedShippingStatus { shippingStatus ?? .ready }

    var savedCarrier: SavedMeasurementCarrier {
        carrier ?? .custom
    }

    var pinned: Bool {
        isPinned ?? false
    }
}

@MainActor @Observable final class SavedMeasurements {
    private(set) var items: [SavedMeasurement] = []
    var error: String?
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Postfit/measurements.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        do {
            items = try JSONDecoder().decode([SavedMeasurement].self, from: Data(contentsOf: url))
        } catch {
            self.error = "Saved measurements could not be read. Your file has been kept."
        }
    }

    @discardableResult func save(
        name: String,
        dimensions: Dimensions,
        padding: Double,
        carrier: SavedMeasurementCarrier = .custom
    ) -> Bool {
        guard dimensions.valid, padding.isFinite, (0...100).contains(padding) else { return false }
        let cleanName = cleanedName(name) ?? "Parcel \(items.count + 1)"

        return persist([
            SavedMeasurement(
                name: cleanName,
                dimensions: dimensions,
                padding: padding,
                carrier: carrier
            )
        ] + items)
    }

    @discardableResult func rename(_ item: SavedMeasurement, to name: String) -> Bool {
        guard let cleanName = cleanedName(name) else { return false }

        return update(item) { savedItem in
            savedItem.name = cleanName
        }
    }

    @discardableResult func updateCarrier(_ item: SavedMeasurement, to carrier: SavedMeasurementCarrier) -> Bool {
        update(item) { savedItem in
            savedItem.carrier = carrier
            savedItem.parcelService = nil
        }
    }

    @discardableResult func updateStatus(_ item: SavedMeasurement, to status: SavedShippingStatus) -> Bool {
        update(item) { $0.shippingStatus = status }
    }

    @discardableResult func updateService(_ item: SavedMeasurement, to service: String) -> Bool {
        update(item) { $0.parcelService = service }
    }

    @discardableResult func updateWeight(_ item: SavedMeasurement, grams: Double?) -> Bool {
        if let grams, !grams.isFinite || grams <= 0 { return false }
        return update(item) { $0.estimatedWeightGrams = grams }
    }

    @discardableResult func togglePin(_ item: SavedMeasurement) -> Bool {
        update(item) { savedItem in
            savedItem.isPinned = !savedItem.pinned
        }
    }

    @discardableResult func duplicate(_ item: SavedMeasurement) -> Bool {
        guard let copyName = cleanedName("Copy of \(item.name)") else { return false }

        return persist([
            SavedMeasurement(
                name: copyName,
                dimensions: item.dimensions,
                padding: item.padding,
                carrier: item.savedCarrier,
                estimatedWeightGrams: item.estimatedWeightGrams,
                parcelService: item.parcelService
            )
        ] + items)
    }

    @discardableResult func delete(_ item: SavedMeasurement) -> Bool {
        persist(items.filter { $0.id != item.id })
    }

    @discardableResult func restore(_ item: SavedMeasurement) -> Bool {
        guard !items.contains(where: { $0.id == item.id }) else { return true }
        return persist([item] + items)
    }

    @discardableResult private func update(
        _ item: SavedMeasurement,
        changes: (inout SavedMeasurement) -> Void
    ) -> Bool {
        persist(items.map { savedItem in
            guard savedItem.id == item.id else { return savedItem }

            var updatedItem = savedItem
            changes(&updatedItem)
            return updatedItem
        })
    }

    private func cleanedName(_ name: String) -> String? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanName.isEmpty ? nil : String(cleanName.prefix(100))
    }

    private func persist(_ next: [SavedMeasurement]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
            items = next
            error = nil
            return true
        } catch {
            self.error = "Could not save changes. Please try again."
            return false
        }
    }
}
