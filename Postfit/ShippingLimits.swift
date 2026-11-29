import Foundation

enum ShippingCategory: String, CaseIterable, Identifiable {
    case letter = "Standard"
    case oversized = "Oversize"
    case parcel = "Parcel"

    var id: String { rawValue }
    var maxWeightGrams: Double {
        switch self {
        case .letter: 50
        case .oversized: 500
        case .parcel: 30_000
        }
    }
    var weightLabel: String { self == .parcel ? "30 kg" : "\(Int(maxWeightGrams)) g" }
    var defaultSize: Dimensions {
        switch self {
        case .letter: Dimensions(length: 22, width: 11, height: 0.2)
        case .oversized: Dimensions(length: 30, width: 22, height: 1)
        case .parcel: Dimensions(length: 30, width: 20, height: 10)
        }
    }
    var limitsLabel: String {
        switch self {
        case .letter: "Standard Lettermail · max 24.5 × 15.6 × 0.5 cm"
        case .oversized: "Oversize Lettermail · max 38 × 27 × 2 cm"
        case .parcel: "Longest side ≤ 200 cm · length + girth ≤ 300 cm"
        }
    }
    var source: URL? {
        URL(string: self == .parcel
            ? "https://www.canadapost-postescanada.ca/cpc/en/support/articles/parcel-services-shipping-in-canada/size-and-weight-restrictions.page"
            : "https://www.canadapost-postescanada.ca/cpc/en/support/articles/lettermail/size-requirements.page")
    }
}

enum ShippingAxis: String, CaseIterable, Identifiable {
    case length = "Length", width = "Width", height = "Thickness / height"
    var id: String { rawValue }
    func value(in size: Dimensions) -> Double {
        switch self {
        case .length: size.length
        case .width: size.width
        case .height: size.height
        }
    }
    func replacing(in size: Dimensions, with value: Double) -> Dimensions {
        Dimensions(length: self == .length ? value : size.length,
                   width: self == .width ? value : size.width,
                   height: self == .height ? value : size.height)
    }
}

/// Domestic maximum-size screening, checked against Canada Post on 2026-11-20.
/// This does not certify contents, minimum parcel sizes, prices or service availability.
enum ShippingLimits {
    static func lengthPlusGirth(_ size: Dimensions) -> Double {
        let sides = size.axes.sorted(by: >)
        return sides[0] + 2 * (sides[1] + sides[2])
    }

    static func withinMaximum(_ size: Dimensions, category: ShippingCategory) -> Bool {
        guard size.valid else { return false }
        let sides = size.axes.sorted(by: >)
        switch category {
        case .letter: return sides[0] <= 24.5 + 0.000001 && sides[1] <= 15.6 + 0.000001 && sides[2] <= 0.5 + 0.000001
        case .oversized: return sides[0] <= 38 + 0.000001 && sides[1] <= 27 + 0.000001 && sides[2] <= 2 + 0.000001
        case .parcel: return sides[0] <= 200 + 0.000001 && lengthPlusGirth(size) <= 300 + 0.000001
        }
    }

    static func sliderMaximum(_ axis: ShippingAxis, size: Dimensions, category: ShippingCategory) -> Double {
        if category != .parcel {
            let maxSize = category == .letter
                ? Dimensions(length: 24.5, width: 15.6, height: 0.5)
                : Dimensions(length: 38, width: 27, height: 2)
            return axis.value(in: maxSize)
        }
        // Girth couples all three axes. Find the largest legal value without altering the others.
        var lower = 0.1
        var upper = 200.0
        if withinMaximum(axis.replacing(in: size, with: upper), category: .parcel) {
            return upper
        }
        for _ in 0..<50 {
            let middle = (lower + upper) / 2
            if withinMaximum(axis.replacing(in: size, with: middle), category: .parcel) {
                lower = middle
            } else { upper = middle }
        }
        return max(0.1, floor(lower * 10) / 10)
    }

    static func result(size: Dimensions, grams: Double?, category: ShippingCategory) -> String {
        guard size.valid else { return "Enter valid outer dimensions" }
        guard withinMaximum(size, category: category) else { return "Exceeds size limit" }
        if category != .parcel {
            let sides = size.axes.sorted(by: >)
            guard sides[0] >= 14, sides[1] >= 9, sides[2] >= 0.018 else {
                return "Below minimum mail dimensions"
            }
        }
        guard let grams else { return "Within maximum size · weight needed" }
        guard grams.isFinite, grams > 0 else { return "Enter a valid packed weight" }
        guard grams <= category.maxWeightGrams else { return "Exceeds weight limit" }
        if category == .letter && grams < 2 { return "Below minimum 2 g weight" }
        if category == .oversized {
            let minimumWeight = withinMaximum(size, category: .letter) ? 3.0 : 5.0
            if grams < minimumWeight {
                return minimumWeight == 3 ? "Below minimum non-standard weight" : "Below minimum 5 g oversize weight"
            }
        }
        return "Within size and weight maxima"
    }
}
