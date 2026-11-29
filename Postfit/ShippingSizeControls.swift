import SwiftUI

struct ShippingSizeControls: View {
    let category: ShippingCategory
    @Binding var size: Dimensions
    @ScaledMetric(relativeTo: .body) private var sliderRowHeight = 104.0

    var body: some View {
        ScrollView(.vertical) {
            controls
        }
        .frame(height: sliderRowHeight)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(ShippingAxis.allCases) { axis in
                let maximum = ShippingLimits.sliderMaximum(axis, size: size, category: category)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(axis.rawValue).font(.subheadline)
                        Spacer()
                        Text("\(axis.value(in: size).formatted(.number.precision(.fractionLength(0...2)))) cm")
                            .font(.subheadline.monospacedDigit())
                    }
                    Slider(value: Binding(
                        get: { min(maximum, max(0.1, axis.value(in: size))) },
                        set: { size = axis.replacing(in: size, with: min(maximum, max(0.1, $0))) }
                    ), in: 0.1...max(0.1001, maximum))
                    .disabled(maximum <= 0.1)
                    .accessibilityLabel(axis.rawValue)
                    .accessibilityValue("\(axis.value(in: size).formatted()) centimetres")
                    Text("Up to \(maximum.formatted(.number.precision(.fractionLength(0...1)))) cm")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(height: sliderRowHeight)
            }
            Text(category.limitsLabel).font(.caption)
            if category == .parcel {
                Text("Length + girth: \(ShippingLimits.lengthPlusGirth(size).formatted(.number.precision(.fractionLength(1)))) / 300 cm")
                    .font(.caption.monospacedDigit())
            }
            Button("Restore default size") { size = category.defaultSize }
        }
    }
}

struct ShippingCategoryResults: View {
    let size: Dimensions
    let grams: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Canada Post · within Canada").font(.headline)
            ForEach(ShippingCategory.allCases) { category in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(category.rawValue).bold()
                        Spacer()
                        Text("Max \(category.weightLabel)").font(.subheadline)
                    }
                    Text(ShippingLimits.result(size: size, grams: grams, category: category))
                        .font(.subheadline)
                    Text(category.limitsLabel).font(.caption).foregroundStyle(.secondary)
                    if let source = category.source { Link("Size and weight rules", destination: source).font(.caption) }
                }
                .padding(12)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            Text("Outer packed dimensions, including bulges. This checks size and weight limits, not contents eligibility, minimum parcel requirements or postage. Confirm thin mail with a ruler.")
                .font(.caption).foregroundStyle(.secondary)
            if size.axes.max() ?? 0 > 100 || size.axes.sorted(by: >)[1] > 76 {
                Text("Parcel oversize surcharges may apply.").font(.caption).foregroundStyle(.orange)
            }
            if let grams, grams > 22_700 {
                Text("An overweight parcel sticker is required above 22.7 kg.").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
