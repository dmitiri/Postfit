import Foundation
import Observation

struct Dimensions: Codable, Equatable {
    let length: Double
    let width: Double
    let height: Double
    var axes: [Double] { [length, width, height] }
    var valid: Bool { axes.allSatisfy { $0.isFinite && $0 > 0 && $0 <= 1000 } }
    var volume: Double { length * width * height }
    var label: String { axes.map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × ") + " cm" }
}
struct PackageOption: Codable, Identifiable {
    let id: String
    let carrier: String
    let name: String
    let publishedDimensionsCm: Dimensions
    let internalDimensionsCm: Dimensions?
    let maxPackedWeightKg: Double?
    let fitAssessmentEnabled: Bool
    let sourceURL: String
    let checkedOn: String
    var dimensions: Dimensions { internalDimensionsCm ?? publishedDimensionsCm }
    var verified: Bool { fitAssessmentEnabled && internalDimensionsCm != nil }
}
struct Catalog: Codable {
    let schemaVersion: Int
    let packages: [PackageOption]
    func validate() throws {
        guard schemaVersion == 1, !packages.isEmpty, packages.count <= 500,
              Set(packages.map(\.id)).count == packages.count,
              packages.allSatisfy({ $0.publishedDimensionsCm.valid && ($0.internalDimensionsCm?.valid ?? true) && (!$0.fitAssessmentEnabled || $0.internalDimensionsCm != nil) }) else { throw URLError(.cannotParseResponse) }
    }
}
struct FitResult {
    let fits: Bool
    let clearance: [Double]
    let unusedVolume: Double
    let unusedPercent: Double
}
enum FitCalculator {
    static func assess(object: Dimensions, package: Dimensions, padding: Double) -> FitResult? {
        guard object.valid, package.valid, padding.isFinite, padding >= 0, padding <= 100 else { return nil }
        let a = object.axes.map { $0 + 2 * padding }
        let permutations = [[0,1,2],[0,2,1],[1,0,2],[1,2,0],[2,0,1],[2,1,0]]
        let clearances = permutations.map { order in zip(package.axes, order.map { a[$0] }).map(-) }
        let best = clearances.max { ($0.min() ?? 0) < ($1.min() ?? 0) }!
        let fits = best.allSatisfy { $0 >= -0.000001 }
        let remaining = max(0, package.volume - a.reduce(1, *))
        return FitResult(fits: fits, clearance: best, unusedVolume: fits ? remaining : 0, unusedPercent: fits ? remaining / package.volume * 100 : 0)
    }
}
@MainActor @Observable final class CatalogStore {
    var packages: [PackageOption] = []
    var status = "Bundled catalog"
    var refreshing = false
    private let endpoint = URL(string: "https://postfit-alpha-0599.web.app/v1/packages.json")!
    private var cache: URL { URL.cachesDirectory.appending(path: "postfit-catalog.json") }
    init() {
        if let data = try? Data(contentsOf: cache), let catalog = try? Self.decode(data) {
            packages = catalog.packages; status = "Saved catalog"
        } else if let url = Bundle.main.url(forResource: "packages", withExtension: "json"),
                  let data = try? Data(contentsOf: url), let catalog = try? Self.decode(data) {
            packages = catalog.packages
        }
    }
    private static func decode(_ data: Data) throws -> Catalog {
        guard data.count < 1_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        let catalog = try JSONDecoder().decode(Catalog.self, from: data)
        try catalog.validate()
        return catalog
    }
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            var request = URLRequest(url: endpoint)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            packages = try Self.decode(data).packages
            try? data.write(to: cache, options: .atomic)
            status = "Updated from Firebase"
        } catch { status = packages.isEmpty ? "Catalog unavailable — try again" : "Offline · using saved catalog" }
    }
}
