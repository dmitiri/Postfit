import Foundation

/// Domestic Regular Parcel base-rate ranges across all 128 rate codes.
/// Consumer prices: effective July 2, 2025; PDF updated September 7, 2026.
/// These are national ranges, not route quotes. Tax, fuel and handling are extra.
enum DomesticParcelEstimate {
    static let source = "https://www.canadapost-postescanada.ca/cpc/doc/en/support/prices/consumer-prices.pdf"

    struct Estimate {
        let lower: Double
        let upper: Double
        let billableKilograms: Double

        var label: String {
            "Around " + lower.formatted(.currency(code: "CAD")) + "–" + upper.formatted(.currency(code: "CAD"))
        }
    }

    static func estimate(grams: Double, length: Double, width: Double, height: Double) -> Estimate? {
        let axes = [length, width, height].sorted(by: >)
        guard grams.isFinite, grams > 0, grams <= 30_000,
              axes.allSatisfy({ $0.isFinite && $0 > 0 }),
              axes[0] <= 200, axes[0] + 2 * (axes[1] + axes[2]) <= 300 else { return nil }
        let billable = max(grams / 1_000, length * width * height / 6_000)
        guard let row = rates.first(where: { billable <= $0.kg }) else { return nil }
        return Estimate(lower: row.low, upper: row.high, billableKilograms: row.kg)
    }

    private static let rates: [(kg: Double, low: Double, high: Double)] = [
        (0.50, 11.24, 21.84),
        (0.75, 11.49, 22.49),
        (1.00, 12.39, 25.67),
        (1.50, 12.45, 29.76),
        (2.00, 12.50, 30.32),
        (2.50, 12.65, 32.73),
        (3.00, 12.79, 35.57),
        (3.50, 13.03, 38.72),
        (4.00, 13.21, 41.84),
        (4.50, 13.39, 44.97),
        (5.00, 13.98, 48.10),
        (5.50, 15.75, 54.58),
        (6.00, 16.02, 57.70),
        (6.50, 16.29, 60.83),
        (7.00, 16.56, 63.95),
        (7.50, 16.83, 67.06),
        (8.00, 17.10, 70.16),
        (8.50, 17.37, 73.24),
        (9.00, 17.64, 76.32),
        (9.50, 17.91, 79.39),
        (10.00, 18.21, 82.43),
        (10.50, 20.50, 85.52),
        (11.00, 20.85, 88.55),
        (11.50, 21.20, 91.58),
        (12.00, 21.55, 94.61),
        (12.50, 21.90, 97.60),
        (13.00, 22.25, 100.60),
        (13.50, 22.60, 103.60),
        (14.00, 22.95, 106.55),
        (14.50, 23.30, 109.55),
        (15.00, 23.65, 112.50),
        (15.50, 24.00, 115.45),
        (16.00, 26.20, 121.79),
        (16.50, 26.64, 127.46),
        (17.00, 26.96, 130.53),
        (17.50, 27.30, 133.58),
        (18.00, 27.67, 136.65),
        (18.50, 27.99, 139.67),
        (19.00, 28.34, 142.70),
        (19.50, 28.68, 145.70),
        (20.00, 29.00, 148.70),
        (20.50, 29.36, 152.97),
        (21.00, 29.67, 157.23),
        (21.50, 29.99, 161.46),
        (22.00, 30.35, 165.65),
        (22.50, 32.49, 170.70),
        (23.00, 32.78, 174.92),
        (23.50, 33.06, 179.09),
        (24.00, 33.36, 183.27),
        (24.50, 33.64, 187.42),
        (25.00, 33.92, 191.55),
        (25.50, 34.22, 195.71),
        (26.00, 34.50, 199.83),
        (26.50, 34.77, 203.92),
        (27.00, 35.05, 208.02),
        (27.50, 35.31, 212.10),
        (28.00, 35.60, 216.15),
        (28.50, 35.86, 220.20),
        (29.00, 36.13, 224.24),
        (29.50, 36.41, 228.26),
        (30.00, 36.68, 232.25),
    ]
}

