import SwiftUI

/// Published retail postage, checked December 4, 2026. CAD, before tax.
/// Route-dependent courier prices must come from a carrier quote.
enum ShippingPostage {
    static let stampSource = "https://www.canadapost-postescanada.ca/cpc/en/personal/stamp-prices.page"
    static let boxSource = "https://www.canadapost-postescanada.ca/cpc/en/personal/stamps-and-packaging/flat-rate-box.page"

    static func kind(for packageID: String) -> String {
        switch packageID {
        case "canada-post-flat-rate-xs": "Extra small"
        case "canada-post-flat-rate-s-2026": "Small"
        case "canada-post-flat-rate-m": "Medium"
        case "canada-post-flat-rate-l": "Large"
        default: "Parcel"
        }
    }

    static func estimate(kind: String, country: String, grams: Double, documents: Bool) -> Double? {
        guard grams.isFinite, grams > 0 else { return nil }
        let boxes: [String: Double] = ["Extra small": 18.99, "Small": 21.99, "Medium": 24.99, "Large": 32.99]
        if let price = boxes[kind] { return country == "CA" && grams <= 5_000 ? price : nil }
        guard country == "CA" || documents else { return nil }
        if kind == "Lettermail", grams <= 50 {
            if country == "CA" { return grams <= 30 ? 1.44 : 1.75 }
            if country == "US" { return grams <= 30 ? 1.75 : 2.61 }
            return grams <= 30 ? 3.65 : 5.21
        }
        guard kind == "Oversized", grams <= 500 else { return nil }
        let limits: [Double] = country == "CA" ? [100, 200, 300, 400, 500] : [100, 200, 500]
        let prices: [Double] = country == "CA" ? [2.61, 4.29, 5.98, 6.85, 7.36]
            : country == "US" ? [4.29, 7.49, 14.99] : [8.60, 14.99, 29.96]
        return zip(limits, prices).first { grams <= $0.0 }?.1
    }
}

struct ShippingEstimateButton: View {
    var carrier: ShippingCarrier = .canadaPost
    var kind = "Parcel"
    var compact = false
    var initialGrams: Double? = nil
    var packedDimensions: Dimensions? = nil
    @State private var showing = false

    var body: some View {
        Button(compact ? "Shipping" : "Shipping location & cost", systemImage: "globe") { showing = true }
            .accessibilityLabel("Shipping location & cost")
            .font(.subheadline)
            .sheet(isPresented: $showing) {
                ShippingEstimateView(initialCarrier: carrier, initialKind: kind, initialGrams: initialGrams, packedDimensions: packedDimensions)
            }
    }
}

private struct ShippingEstimateView: View {
    let initialCarrier: ShippingCarrier
    let initialKind: String
    var initialGrams: Double? = nil
    var packedDimensions: Dimensions? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shipping.destinationCountry") private var country = "CA"
    @AppStorage("shipping.originPostal") private var originPostal = ""
    @AppStorage("shipping.destinationPostal") private var destinationPostal = ""
    @State private var carrier = ShippingCarrier.canadaPost
    @State private var kind = "Parcel"
    @State private var grams = ""
    @State private var documents = false
    @State private var service = "Confirm service"
    @State private var quote = ""
    @State private var showFees = false

    private static let countries = Locale.Region.isoRegions.compactMap { region -> (String, String)? in
        guard region.identifier.count == 2,
              let name = Locale.current.localizedString(forRegionCode: region.identifier) else { return nil }
        return (region.identifier, name)
    }.sorted {
        let priority = ["CA": 0, "US": 1]
        let left = priority[$0.0] ?? 2
        let right = priority[$1.0] ?? 2
        return left == right ? $0.1.localizedCompare($1.1) == .orderedAscending : left < right
    }

    private var weight: Double { Double(grams.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    private var published: Double? {
        guard carrier == .canadaPost else { return nil }
        return ShippingPostage.estimate(kind: kind, country: country, grams: weight, documents: documents)
    }
    private var enteredQuote: Double? {
        guard let amount = Double(quote.replacingOccurrences(of: ",", with: ".")), amount.isFinite, amount > 0 else { return nil }
        return amount
    }
    private var international: Bool { country != "CA" }
    private var fees: String {
        let common = "Shipping is not the total landed cost. Duties, taxes, brokerage or carrier processing fees may be payable separately by the recipient. Confirm who pays before promising a buyer a total."
        guard carrier == .ups else { return common }
        return common + " UPS fees depend on the route and service. Standard can carry separate brokerage charges; some Worldwide services include routine clearance, but duties, taxes and other clearance or disbursement charges can still apply."
    }
    private var calculator: String {
        switch carrier {
        case .canadaPost: "https://www.canadapost-postescanada.ca/cpc/en/tools/find-a-rate.page"
        case .ups: "https://www.ups.com/ca/en/shipping/quote"
        case .purolator: "https://public.purolator.com/estimate?lang=en"
        }
    }
    private var quoteKey: String {
        [country, originPostal, destinationPostal, carrier.rawValue, kind, grams, service, String(documents)].joined(separator: "|")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Shipping location") {
                    LabeledContent("From", value: "Canada")
                    TextField("Origin postal code", text: $originPostal)
                    Picker("Ship to", selection: $country) {
                        ForEach(Self.countries, id: \.0) { code, name in
                            Text(name).tag(code)
                        }
                    }
                    TextField("Destination postal / ZIP code", text: $destinationPostal)
                }
                Section("Shipment") {
                    Picker("Carrier", selection: $carrier) {
                        ForEach(ShippingCarrier.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if carrier == .canadaPost {
                        Picker("Packaging", selection: $kind) {
                            ForEach(["Lettermail", "Oversized", "Parcel", "Extra small", "Small", "Medium", "Large"], id: \.self) { value in
                                Text(["Extra small", "Small", "Medium", "Large"].contains(value) ? "Flat-rate · " + value : value).tag(value)
                            }
                        }
                    }
                    if let packedDimensions {
                        LabeledContent("Package size", value: packedDimensions.label)
                        Text("Confirm these are the outside dimensions of your finished package.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    TextField("Packed weight (grams)", text: $grams)
                        .keyboardType(.decimalPad)
                    if international && carrier == .canadaPost && (kind == "Lettermail" || kind == "Oversized") {
                        Toggle("Documents only (no goods)", isOn: $documents)
                        Text("International letter postage is for eligible documents. Goods need a parcel service and customs declaration.")
                            .font(.caption)
                    }
                    if carrier == .ups {
                        Picker("Service", selection: $service) {
                            ForEach(["Confirm service", "Standard", "Worldwide Expedited", "Worldwide Express", "Other"], id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                    }
                }
                Section("Estimated shipping") {
                    if let amount = published ?? enteredQuote {
                        Text("Around " + amount.formatted(.currency(code: "CAD")))
                            .font(.title2.bold()).foregroundStyle(.yellow)
                        Text(published != nil ? "Published retail postage before tax. Estimate only; confirm size, contents and service availability." : "Based on the carrier quote you entered. Confirm its included charges and expiry.")
                            .font(.caption)
                    } else {
                        Text(weight > 0 ? "Check price with the carrier" : "Enter packed weight first")
                            .font(.headline).foregroundStyle(.yellow)
                        Text(unavailableReason).font(.caption)
                    }
                    if published != nil {
                        Text("Rates checked Dec 4, 2026. Standard domestic mail uses the single-stamp price.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let url = URL(string: kind == "Lettermail" || kind == "Oversized" ? ShippingPostage.stampSource : ShippingPostage.boxSource) {
                            Link("Published rates & eligibility", destination: url)
                        }
                    } else {
                        if let url = URL(string: calculator) { Link(carrier == .canadaPost ? "Canada Post · Find a rate" : "Find carrier rates", destination: url) }
                        Text("The calculator opens in your browser. Enter your shipment details there, then optionally record the price here.")
                            .font(.caption)
                        ShareLink(item: shipmentSummary) {
                            Label("Share shipment details", systemImage: "square.and.arrow.up")
                        }
                        TextField("Price from calculator (CAD, optional)", text: $quote).keyboardType(.decimalPad)
                    }
                    Text("Not a guaranteed price or a landed-cost total.").font(.caption)
                }
                if international {
                    Section("Possible extra charges") {
                        Label("Your buyer may receive a separate bill", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Text(fees).font(.callout)
                        Button("Review fee warning") { showFees = true }
                        if carrier == .ups, let url = URL(string: "https://www.ups.com/ca/en/support/international-tools-resources/understanding-customs") {
                            Link("UPS customs information", destination: url)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PackagingAppearance.background)
            .navigationTitle("Shipping estimate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                carrier = initialCarrier
                kind = initialKind
                grams = initialGrams.map { $0.formatted(.number.grouping(.never)) } ?? ""
                showFees = international
            }
            .onChange(of: country) { _, _ in destinationPostal = ""; showFees = international }
            .onChange(of: carrier) { _, _ in service = "Confirm service"; showFees = international }
            .onChange(of: service) { _, _ in showFees = international }
            .onChange(of: quoteKey) { _, _ in quote = "" }
            .alert("Possible charges beyond shipping", isPresented: $showFees) {
                Button("Got it", role: .cancel) { }
            } message: { Text(fees) }
        }
    }

    private var shipmentSummary: String {
        "Carrier: \(carrier.rawValue)\nFrom: Canada \(originPostal)\nTo: \(country) \(destinationPostal)\nPacked weight: \(grams) g\nSize: \(packedDimensions?.label ?? "Confirm packed dimensions")"
    }

    private var unavailableReason: String {
        if carrier != .canadaPost || kind == "Parcel" {
            return "This price depends on your route, package dimensions, weight and service."
        }
        if international && !["Lettermail", "Oversized"].contains(kind) {
            return "Canada Post flat-rate boxes are domestic only. Choose an international parcel service."
        }
        if international && !documents { return "Choose a parcel service for goods, or confirm documents only." }
        if weight <= 0 || !weight.isFinite { return "Enter a valid packed weight to estimate postage." }
        return "This weight exceeds the selected packaging limit. Choose a larger mail category or a parcel service."
    }
}
