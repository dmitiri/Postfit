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

/// Illustrative demo pricing only. Factors are product-demo assumptions, not carrier tariffs.
enum DemoShippingEstimate {
    static func label(service: String, country: String, grams: Double, size: Dimensions) -> String? {
        guard grams.isFinite, grams > 0, grams <= 30_000, size.valid,
              ShippingLimits.withinMaximum(size, category: .parcel) else { return nil }
        let billable = max(grams / 1_000, size.volume / 5_000)
        guard billable.isFinite, billable <= 70 else { return nil }
        let factors: [String: Double] = [
            "Regular Parcel": 1, "Expedited Parcel": 1.15, "Xpresspost": 1.5, "Priority": 2,
            "UPS Standard": 1.1, "UPS Expedited": 1.45, "UPS Express": 1.9,
            "Purolator Ground": 1.1, "Purolator Express": 1.65
        ]
        guard let factor = factors[service] else { return nil }
        let routeFactor = country == "CA" ? 1.0 : country == "US" ? 1.8 : 3.0
        let amount = ((12 + billable * 2.5) * factor * routeFactor).rounded(.up)
        return "Around " + amount.formatted(.currency(code: "CAD"))
    }
}

struct ShippingEstimateButton: View {
    var carrier: ShippingCarrier = .canadaPost
    var kind = "Parcel"
    var compact = false
    var initialGrams: Double? = nil
    var packedDimensions: Dimensions? = nil
    var initialParcelService = "Regular Parcel"
    var onParcelServiceChange: ((String) -> Void)? = nil
    @State private var showing = false

    var body: some View {
        Button(compact ? "Shipping" : "Shipping location & cost", systemImage: "globe") { showing = true }
            .accessibilityLabel("Shipping location & cost")
            .font(.subheadline)
            .sheet(isPresented: $showing) {
                ShippingEstimateView(initialCarrier: carrier, initialKind: kind, initialGrams: initialGrams, packedDimensions: packedDimensions, initialParcelService: initialParcelService, onParcelServiceChange: onParcelServiceChange)
            }
    }
}

private struct ShippingEstimateView: View {
    let initialCarrier: ShippingCarrier
    let initialKind: String
    var initialGrams: Double? = nil
    var packedDimensions: Dimensions? = nil
    var initialParcelService = "Regular Parcel"
    var onParcelServiceChange: ((String) -> Void)? = nil
    @State private var parcelService = "Regular Parcel"
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shipping.destinationCountry") private var country = "CA"
    @AppStorage("shipping.originPostal") private var originPostal = ""
    @AppStorage("shipping.destinationPostal") private var destinationPostal = ""
    @State private var carrier = ShippingCarrier.canadaPost
    @State private var kind = "Parcel"
    @State private var grams = ""
    @State private var documents = false
    @State private var service = "Confirm service"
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
    private var parcelEstimate: DomesticParcelEstimate.Estimate? {
        guard carrier == .canadaPost, country == "CA", kind == "Parcel", parcelService == "Regular Parcel",
              let size = packedDimensions else { return nil }
        return DomesticParcelEstimate.estimate(grams: weight, length: size.length, width: size.width, height: size.height)
    }
    private var demoEstimate: String? {
        guard published == nil, parcelEstimate == nil, let size = packedDimensions,
              carrier != .canadaPost || kind == "Parcel" else { return nil }
        let selected = carrier == .canadaPost ? parcelService
            : carrier == .ups ? service : initialParcelService
        return DemoShippingEstimate.label(service: selected, country: country, grams: weight, size: size)
    }
    private var international: Bool { country != "CA" }
    private var fees: String {
        let common = "Shipping is not the total landed cost. Duties, taxes, brokerage or carrier processing fees may be payable separately by the recipient. Confirm who pays before promising a buyer a total."
        guard carrier == .ups else { return common }
        return common + " UPS fees depend on the route and service. Standard can carry separate brokerage charges; some Worldwide services include routine clearance, but duties, taxes and other clearance or disbursement charges can still apply."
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
                    if carrier == .canadaPost && kind == "Parcel" {
                        Picker("Service", selection: $parcelService) {
                            ForEach(["Regular Parcel", "Expedited Parcel", "Xpresspost", "Priority"], id: \.self) {
                                Text($0).tag($0)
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
                            ForEach(["UPS Standard", "UPS Expedited", "UPS Express"], id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                    }
                }
                Section("Estimated shipping") {
                    if let amount = published {
                        Text("Around " + amount.formatted(.currency(code: "CAD")))
                            .font(.title.bold()).foregroundStyle(.green)
                        Text("Published retail postage before tax. Confirm package eligibility.")
                            .font(.caption)
                    } else if let estimate = parcelEstimate {
                        Text(estimate.label)
                            .font(.title.bold()).foregroundStyle(.green)
                        Text("Regular Parcel · Canada-wide base-price range")
                            .font(.subheadline)
                        Text("Uses packed dimensions and weight. Route determines the price within this range. Postal codes are saved but do not narrow this offline estimate.")
                            .font(.caption)
                        Text("Billable weight bracket: " + estimate.billableKilograms.formatted() + " kg")
                            .font(.caption)
                        Text("Excludes tax, fuel, handling and optional services. Published table effective July 2, 2025; checked Dec 6, 2026.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let estimate = demoEstimate {
                        Text(estimate).font(.title.bold()).foregroundStyle(.green)
                    } else {
                        Text(weight > 0 && weight.isFinite ? "Estimate unavailable" : "Enter packed weight first")
                            .font(.headline).foregroundStyle(.green)
                        Text(unavailableReason).font(.caption)
                    }
                    Text("Estimate only—not a guaranteed total.").font(.caption)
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
                parcelService = initialParcelService
                service = initialCarrier == .ups ? initialParcelService : "UPS Standard"
                grams = initialGrams.map { $0.formatted(.number.grouping(.never)) } ?? ""
                showFees = international
            }
            .onChange(of: parcelService) { _, value in onParcelServiceChange?(value) }
            .onChange(of: country) { _, _ in destinationPostal = ""; showFees = international }
            .onChange(of: carrier) { _, _ in service = "UPS Standard"; showFees = international }
            .onChange(of: service) { _, _ in showFees = international }
            .alert("Possible charges beyond shipping", isPresented: $showFees) {
                Button("Got it", role: .cancel) { }
            } message: { Text(fees) }
        }
    }

    private var unavailableReason: String {
        if carrier != .canadaPost {
            return "Offline prices are currently available for Canada Post only."
        }
        if kind == "Parcel" {
            if parcelService != "Regular Parcel" { return "An offline rate table for " + parcelService + " is not available yet. Regular Parcel prices are not used for this service." }
            if international { return "International parcel rates are not included in the offline tables yet." }
            if packedDimensions == nil { return "Add or scan the packed dimensions to calculate a parcel estimate." }
            return "Enter a positive packed weight. This table supports up to 30 kg billable weight, a 200 cm longest side and 300 cm length plus girth. Bulky, light parcels may exceed the billable-weight table."
        }
        if international && !["Lettermail", "Oversized"].contains(kind) {
            return "Canada Post flat-rate boxes are domestic only. Choose an international parcel service."
        }
        if international && !documents { return "Choose a parcel service for goods, or confirm documents only." }
        if weight <= 0 || !weight.isFinite { return "Enter a valid packed weight to estimate postage." }
        return "This weight exceeds the selected packaging limit. Choose a larger mail category or a parcel service."
    }
}
