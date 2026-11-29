import SwiftUI

struct CarrierGlass: ViewModifier {
    let carrier: ShippingCarrier
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: 22).fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 22)
                        .fill(LinearGradient(colors: [carrier.color.opacity(0.42), carrier.color.opacity(0.12), .clear],
                                             startPoint: .top, endPoint: .bottom))
                }
        }
    }
}

struct DimensionEditor: View {
    @Binding var size: Dimensions
    var category: ShippingCategory? = nil
    var carrier: ShippingCarrier = .canadaPost
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text(size.label).font(.title2.monospacedDigit().bold())
                    ForEach(ShippingAxis.allCases) { axis in
                        let maximum = category.map { ShippingLimits.sliderMaximum(axis, size: size, category: $0) } ?? max(100, axis.value(in: size).rounded(.up))
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(axis == .height ? "Height" : axis.rawValue).font(.headline)
                                Spacer()
                                Text("\(axis.value(in: size).formatted(.number.precision(.fractionLength(0...2)))) cm")
                                    .monospacedDigit()
                            }
                            Slider(value: Binding(
                                get: { min(maximum, max(0.1, axis.value(in: size))) },
                                set: { size = axis.replacing(in: size, with: $0) }
                            ), in: 0.1...max(0.1001, maximum))
                            .accessibilityLabel(axis.rawValue)
                        }
                    }
                }
                .padding(24)
                .modifier(CarrierGlass(carrier: carrier))
                .padding(20)
            }
            .background(Color(red: 0.15, green: 0.25, blue: 0.33).ignoresSafeArea())
            .navigationTitle("Adjust dimensions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", systemImage: "chevron.left") { dismiss() }
                }
            }
        }
    }
}

struct DarkActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(.white)
            .background(Color(white: configuration.isPressed ? 0.27 : 0.19), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
