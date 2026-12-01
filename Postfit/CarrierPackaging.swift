import SwiftUI
#if os(iOS)
import ARKit
import AVFoundation
#endif

enum PackagingAppearance {
    static let background = Color(white: 0.12)
    static let surface = Color(white: 0.19)
}

enum ShippingCarrier: String, CaseIterable, Identifiable {
    case canadaPost = "Canada Post"
    case purolator = "Purolator"
    case ups = "UPS"

    var id: String { rawValue }
    var logoAsset: String {
        switch self {
        case .canadaPost: "CarrierCanadaPost"
        case .purolator: "CarrierPurolator"
        case .ups: "CarrierUPS"
        }
    }
    static let browsingOrder: [Self] = [.canadaPost, .ups, .purolator]
    var color: Color {
        switch self {
        case .canadaPost: .red
        case .purolator: Color(red: 0.2, green: 0.48, blue: 1)
        case .ups: Color(red: 1, green: 0.77, blue: 0.2)
        }
    }
}

/// Flat packaging has no invented depth; only rigid boxes enable a box preview.
struct CarrierSupply: Identifiable {
    let id: String
    let name: String
    let sizeLabel: String
    let note: String
    let source: String
    let package: PackageOption?

    init(package: PackageOption) {
        id = package.id
        name = package.name
        sizeLabel = package.dimensions.label
        note = "Published size · confirm internal fit."
        source = package.sourceURL
        self.package = package
    }

    init(id: String, name: String, sizeLabel: String, note: String, source: String, package: PackageOption? = nil) {
        self.id = id
        self.name = name
        self.sizeLabel = sizeLabel
        self.note = note
        self.source = source
        self.package = package
    }
}

enum CarrierPackaging {
    static let upsSource = "https://www.ups.com/assets/resources/webcontent/en_CA/rate_guide_ca.pdf"
    static let purolatorSource = "https://www.purolator.com/en/resources-support/how-package/packaging-solutions-supplies"
    static let purolatorBoxSource = "https://ferniechamber.com/visitor-information-centre/package-pickup-and-dropoff-in-fernie-bc/"

    static func supplies(for carrier: ShippingCarrier, catalog: [PackageOption]) -> [CarrierSupply] {
        switch carrier {
        case .canadaPost:
            return catalog.filter { $0.carrier == carrier.rawValue }.map(CarrierSupply.init(package:))
        case .ups: return ups
        case .purolator: return purolator
        }
    }

    private static func box(_ id: String, _ name: String, carrier: ShippingCarrier, sides: [Double], source: String, note: String) -> CarrierSupply {
        let dimensions = Dimensions(length: sides[0], width: sides[1], height: sides[2])
        let package = PackageOption(id: id, carrier: carrier.rawValue, name: name,
                                    publishedDimensionsCm: dimensions, internalDimensionsCm: nil,
                                    maxPackedWeightKg: nil, fitAssessmentEnabled: false,
                                    sourceURL: source, checkedOn: "2026-11-20")
        return CarrierSupply(id: id, name: name, sizeLabel: dimensions.label,
                             note: note, source: source, package: package)
    }

    // Rounded metric dimensions from the UPS Canada guide, packaging page 132.
    static let ups: [CarrierSupply] = [
        box("ups-small", "Express Box · Small", carrier: .ups, sides: [33, 28, 5], source: upsSource, note: "Rounded published size · Express services."),
        box("ups-medium", "Express Box · Medium", carrier: .ups, sides: [40, 29, 8], source: upsSource, note: "Rounded published size · Express services."),
        box("ups-large", "Express Box · Large", carrier: .ups, sides: [46, 32, 8], source: upsSource, note: "Rounded published size · Express services."),
        CarrierSupply(id: "ups-letter", name: "Express Envelope · Letter", sizeLabel: "32 × 24 cm", note: "Flat dimensions · document envelope.", source: upsSource),
        CarrierSupply(id: "ups-legal", name: "Express Envelope · Legal", sizeLabel: "38 × 24 cm", note: "Flat dimensions · document envelope.", source: upsSource),
        CarrierSupply(id: "ups-pak", name: "Express Pak", sizeLabel: "41 × 30 cm", note: "Flat dimensions · flexible polybag.", source: upsSource),
        CarrierSupply(id: "ups-pad-pak", name: "Express Pad Pak", sizeLabel: "37 × 30.5 cm", note: "Flat dimensions · padded packaging.", source: upsSource),
        CarrierSupply(id: "ups-hard-pak", name: "Express Hard Pak", sizeLabel: "31 × 28 cm", note: "Flat dimensions · protective packaging.", source: upsSource),
        CarrierSupply(id: "ups-tube", name: "Express Tube", sizeLabel: "97 × 15 × 15 cm", note: "Triangular tube · rounded published dimensions.", source: upsSource)
    ]

    static let purolator: [CarrierSupply] = [
        box("purolator-box", "Express Box", carrier: .purolator, sides: [45.72, 30.48, 8.89], source: purolatorBoxSource,
            note: "18 × 12 × 3.5 in · size listed by a Purolator shipping agent; confirm your box."),
        CarrierSupply(id: "purolator-envelope", name: "Express Envelope", sizeLabel: "Confirm size with Purolator",
                      note: "Document envelope · exact dimensions not published in the supplies guide.",
                      source: "https://www.purolator.com/en/resources-support/faqs/shipping"),
        CarrierSupply(id: "purolator-pack", name: "Express Pack", sizeLabel: "Confirm size with Purolator",
                      note: "Flexible bag · exact dimensions not published in the supplies guide.", source: purolatorSource)
    ]
}

struct CarrierPackagingView: View {
    let packages: [PackageOption]
    let object: Dimensions?
    let padding: Double
    let preview: (PackageOption) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(ShippingCarrier.browsingOrder) { carrier in
                        NavigationLink {
                            if carrier == .canadaPost {
                                CanadaPostCategories(packages: packages, object: object,
                                                     padding: padding, preview: preview)
                            } else {
                                CarrierSizeList(carrier: carrier,
                                                supplies: CarrierPackaging.supplies(for: carrier, catalog: packages),
                                                object: object, padding: padding, preview: preview)
                            }
                        } label: {
                            HStack(spacing: 16) {
                                CarrierBrand(carrier: carrier)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(24)
                            .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .background(PackagingAppearance.background.ignoresSafeArea())
            .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
            .navigationTitle("Packaging")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ShippingEstimateButton() } }
        }
    }
}

private struct CanadaPostCategories: View {
    let packages: [PackageOption]
    let object: Dimensions?
    let padding: Double
    let preview: (PackageOption) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                ForEach(ShippingCategory.allCases) { category in
                    NavigationLink {
                        CanadaPostCategoryDetails(category: category, packages: packages,
                                                  object: object, padding: padding, preview: preview)
                    } label: {
                        HStack(spacing: 20) {
                            Text(category.packagingTitle)
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            PackagingCategoryIllustration(category: category)
                                .frame(width: 82, height: 82)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 30)
                        .frame(minHeight: 140)
                        .contentShape(RoundedRectangle(cornerRadius: 24))
                        .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
        .background(PackagingAppearance.background.ignoresSafeArea())
        .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
        .navigationTitle("Canada Post")
    }
}

private extension ShippingCategory {
    var packagingTitle: String {
        switch self {
        case .letter: "Lettermail"
        case .oversized: "Oversized"
        case .parcel: "Parcel"
        }
    }

}

private struct PackagingCategoryIllustration: View {
    let category: ShippingCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let interval = category == .letter ? 0.17 : 0.14
        TimelineView(.animation(minimumInterval: interval, paused: reduceMotion)) { context in
            let frame = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate / interval) % 2
            Image("Packaging" + category.packagingTitle + String(frame))
                .resizable()
                .scaledToFit()
        }
    }
}

private struct CanadaPostCategoryDetails: View {
    let category: ShippingCategory
    let packages: [PackageOption]
    let object: Dimensions?
    let padding: Double
    let preview: (PackageOption) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ShippingEstimateButton(carrier: .canadaPost, kind: category.packagingTitle)
                Text(category.limitsLabel).font(.title3)
                Text("Maximum packed weight: " + category.weightLabel)
                if let source = category.source {
                    Link("Size and weight rules", destination: source)
                }
                CategoryCameraPreview(category: category)
                if category == .parcel {
                    Text("Flat-rate boxes").font(.headline)
                    ForEach(CarrierPackaging.supplies(for: .canadaPost, catalog: packages)) { supply in
                        CarrierSupplyCard(supply: supply, color: .red, object: object,
                                          padding: padding, preview: preview)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .padding(.bottom, 88)
        }
        .background(PackagingAppearance.background.ignoresSafeArea())
        .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
        .navigationTitle(category.packagingTitle)
    }
}

private struct CategoryCameraPreview: View {
    let category: ShippingCategory
    @State private var size: Dimensions
    @State private var placementRequest = UUID()
    @State private var message = "Tap a table or floor to place the box."
    @State private var cameraAllowed = false
    @State private var permissionChecked = false

    init(category: ShippingCategory) {
        self.category = category
        _size = State(initialValue: category.defaultSize)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottom) {
                #if os(iOS)
                if cameraAllowed && ARWorldTrackingConfiguration.isSupported {
                    BoxARView(dimensions: size, message: $message,
                              placementRequest: placementRequest, carrier: .canadaPost)
                } else {
                    ContentUnavailableView(cameraAllowed ? "AR unavailable" : "Camera access",
                        systemImage: "camera",
                        description: Text(permissionChecked
                            ? "Enable camera access in Settings to preview packaging."
                            : "Starting camera…"))
                }
                #else
                Text("Use an iPhone or iPad to preview this package.")
                #endif
                if cameraAllowed && !message.isEmpty {
                    Text(message).font(.caption).padding(10)
                        .background(PackagingAppearance.surface, in: Capsule()).padding(12)
                }
            }
            .frame(height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            Text(size.label).font(.headline.monospacedDigit())
            ForEach(ShippingAxis.allCases) { axis in
                let maximum = ShippingLimits.sliderMaximum(axis, size: size, category: category)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(axis.rawValue)
                        Spacer()
                        Text("\(axis.value(in: size).formatted(.number.precision(.fractionLength(0...2)))) cm")
                            .monospacedDigit()
                    }
                    Slider(value: Binding(
                        get: { min(maximum, max(0.1, axis.value(in: size))) },
                        set: { size = axis.replacing(in: size, with: min(maximum, max(0.1, $0))) }
                    ), in: 0.1...max(0.1001, maximum))
                    .accessibilityLabel(axis.rawValue)
                }
            }
            Button("Reset placement", systemImage: "arrow.counterclockwise") { placementRequest = UUID() }
        }
        .padding(16)
        .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 24))
        .task {
            #if os(iOS)
            cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)
            permissionChecked = true
            #endif
        }
    }
}

private struct CarrierSizeList: View {
    let carrier: ShippingCarrier
    let supplies: [CarrierSupply]
    let object: Dimensions?
    let padding: Double
    let preview: (PackageOption) -> Void
    @State private var selectedID = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Packaging", selection: $selectedID) {
                    ForEach(supplies) { Text($0.name).tag($0.id) }
                }.pickerStyle(.menu)
                if let supply = supplies.first(where: { $0.id == selectedID }) ?? supplies.first {
                    Text(supply.name).font(.headline)
                    SupplyCameraDetails(supply: supply, carrier: carrier).id(supply.id)
                    Text(supply.note).font(.caption)
                    if let url = URL(string: supply.source) { Link("Size details", destination: url) }
                }
            }.padding(20)
        }
        .background(PackagingAppearance.background.ignoresSafeArea())
        .navigationTitle(carrier.rawValue)
        .onAppear { if selectedID.isEmpty { selectedID = supplies.first?.id ?? "" } }
    }
}

private struct CarrierSupplyCard: View {
    let supply: CarrierSupply
    let color: Color
    let object: Dimensions?
    let padding: Double
    let preview: (PackageOption) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(supply.name).font(.headline)
            if let package = supply.package {
                ShippingEstimateButton(carrier: ShippingCarrier(rawValue: package.carrier) ?? .canadaPost,
                                       kind: ShippingPostage.kind(for: package.id))
            }
            Text(supply.sizeLabel).font(.title3.monospacedDigit())
            Text(supply.note).font(.caption).foregroundStyle(.secondary)
            if let package = supply.package, let object,
               let fit = FitCalculator.assess(object: object, package: package.dimensions, padding: padding) {
                Text(fit.fits ? "Within listed dimensions · internal fit unverified" : "Too large for listed dimensions")
                    .font(.subheadline).foregroundStyle(fit.fits ? color : .orange)
            }
            HStack {
                SupplyPreviewButton(supply: supply,
                                    carrier: ShippingCarrier(rawValue: supply.package?.carrier ?? "") ?? (supply.id.hasPrefix("ups-") ? .ups : supply.id.hasPrefix("purolator-") ? .purolator : .canadaPost),
                                    preview: preview)
                Spacer()
                if let url = URL(string: supply.source) {
                    Link("Source", destination: url).font(.caption)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

struct CarrierBrand: View {
    let carrier: ShippingCarrier

    var body: some View {
        HStack(spacing: 10) {
            Image(carrier.logoAsset)
                .resizable()
                .scaledToFit()
                .frame(width: carrier == .purolator ? 150 : 34, height: 34)
                .accessibilityHidden(true)
            if carrier != .purolator {
                Text(carrier.rawValue).font(.headline)
            }
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(carrier.rawValue)
    }
}
