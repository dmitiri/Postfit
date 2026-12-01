import SwiftUI
#if os(iOS)
import ARKit
import AVFoundation
#endif

struct PackagingOverlay: View {
    let packages: [PackageOption]
    var requestedPackage: PackageOption? = nil
    var requestID = UUID()
    @State private var visibleCarrier: ShippingCarrier? = .canadaPost
    private var carrier: ShippingCarrier { visibleCarrier ?? .canadaPost }
    @State private var canadaPostDimensions: Dimensions? = ShippingCategory.parcel.defaultSize
    @State private var selectedIDs: [ShippingCarrier: String] = [:]
    @State private var reset = UUID()
    @State private var previewPackage: PackageOption?
    @State private var placementRequest: UUID? = UUID()
    @State private var message = "Tap a table or floor to place the box."
    @State private var allowed = false
    @Environment(\.scenePhase) private var phase
    @ScaledMetric(relativeTo: .body) private var panelHeight = 240.0

    private var dimensions: Dimensions? {
        if let previewPackage { return previewPackage.dimensions }
        if carrier == .canadaPost { return canadaPostDimensions }
        let supplies = CarrierPackaging.supplies(for: carrier, catalog: packages)
        let selected = supplies.first { $0.id == selectedIDs[carrier] } ?? supplies.first
        return selected?.package?.dimensions
    }

    private func placePreview(_ package: PackageOption) {
        visibleCarrier = ShippingCarrier(rawValue: package.carrier) ?? .canadaPost
        selectedIDs[visibleCarrier ?? .canadaPost] = package.id
        previewPackage = package
        placementRequest = UUID()
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                #if os(iOS)
                if allowed && ARWorldTrackingConfiguration.isSupported && phase == .active, let dimensions {
                    BoxARView(dimensions: dimensions, message: $message, placementRequest: placementRequest, carrier: carrier).id(reset).ignoresSafeArea()
                } else {
                    Text(dimensions == nil
                         ? "Choose Dimensions & camera to enter the packed size."
                         : "Camera preview needs a compatible iPhone and camera access.")
                        .multilineTextAlignment(.center).padding()
                }
                #else
                Text("Use an iPhone for the camera overlay.")
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(ShippingCarrier.allCases) { page in
                            VStack(spacing: 8) {
                                ScrollView {
                                    if page == .canadaPost {
                                        CanadaPostPanel(packages: packages, dimensions: $canadaPostDimensions, selectedPackage: previewPackage,
                                                        reset: { reset = UUID(); placementRequest = UUID() },
                                                        preview: placePreview)
                                    } else {
                                        CarrierSupplyPanel(
                                            carrier: page,
                                            supplies: CarrierPackaging.supplies(for: page, catalog: packages),
                                            selection: Binding(
                                                get: { selectedIDs[page] ?? CarrierPackaging.supplies(for: page, catalog: packages).first?.id ?? "" },
                                                set: { selectedIDs[page] = $0; previewPackage = nil }
                                            ),
                                            reset: { reset = UUID(); placementRequest = UUID() },
                                            preview: placePreview
                                        )
                                    }
                                }
                            }
                            .padding(14)
                            .modifier(CarrierGlass(carrier: page))
                            .frame(width: max(1, geometry.size.width - 64))
                            .id(page)
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, 32, for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .scrollPosition(id: $visibleCarrier, anchor: .center)
                .frame(height: min(panelHeight, geometry.size.height * 0.65))
                .padding(.bottom, 12)
            }
        }
        .onChange(of: requestID, initial: true) { _, _ in
            if let requestedPackage { placePreview(requestedPackage) }
        }
        .onChange(of: visibleCarrier) { _, value in
            if let previewPackage, previewPackage.carrier != value?.rawValue { self.previewPackage = nil }
        }
        .onChange(of: canadaPostDimensions) { _, _ in
            if carrier == .canadaPost { previewPackage = nil }
        }
        .overlay(alignment: .top) {
            if message == "Point your camera at the floor to place the box." {
                Text(message).font(.callout).padding(12)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 12)
            }
        }
        .task(id: phase) {
            #if os(iOS)
            guard phase == .active, ARWorldTrackingConfiguration.isSupported else { return }
            allowed = await AVCaptureDevice.requestAccess(for: .video)
            #endif
        }
    }
}

private struct CarrierSupplyPanel: View {
    let carrier: ShippingCarrier
    let supplies: [CarrierSupply]
    @Binding var selection: String
    let reset: () -> Void
    let preview: (PackageOption) -> Void

    var body: some View {
        let supply = supplies.first(where: { $0.id == selection }) ?? supplies.first
        VStack(alignment: .leading, spacing: 12) {
            CarrierPanelHeader(carrier: carrier, reset: reset,
                               canReset: supply?.package != nil,
                               details: [supply?.name, supply?.sizeLabel, supply?.note].compactMap { $0 }.joined(separator: "\n\n"),
                               source: supply.flatMap { URL(string: $0.source) })
            Picker("Packaging", selection: $selection) {
                ForEach(supplies) { supply in
                    Text(supply.name).tag(supply.id)
                }
            }
            .pickerStyle(.menu)
            if let supply {
                SupplyPreviewButton(supply: supply, carrier: carrier, preview: preview)
            }
            ShippingEstimateButton(carrier: carrier)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CanadaPostPanel: View {
    let packages: [PackageOption]
    @Binding var dimensions: Dimensions?
    let selectedPackage: PackageOption?
    let reset: () -> Void
    let preview: (PackageOption) -> Void
    @State private var category = ShippingCategory.parcel
    @State private var ownBox = true
    @State private var letterSize = ShippingCategory.letter.defaultSize
    @State private var oversizedSize = ShippingCategory.oversized.defaultSize
    @State private var parcelSize = ShippingCategory.parcel.defaultSize
    @State private var parcelID = ""
    @State private var adjusting = false

    private var canadaPostPackages: [PackageOption] { packages.filter { $0.carrier == ShippingCarrier.canadaPost.rawValue } }
    private var parcel: PackageOption? { canadaPostPackages.first { $0.id == parcelID } ?? canadaPostPackages.first }
    private var sizeBinding: Binding<Dimensions> {
        switch category {
        case .letter: $letterSize
        case .oversized: $oversizedSize
        case .parcel: $parcelSize
        }
    }
    private var currentDimensions: Dimensions? {
        category == .parcel && !ownBox ? parcel?.dimensions : sizeBinding.wrappedValue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CarrierPanelHeader(
                carrier: .canadaPost, reset: reset, canReset: currentDimensions != nil,
                details: category == .parcel && !ownBox
                    ? [parcel?.name, parcel?.dimensions.label, "Flat-rate boxes keep their published sizes. Confirm internal fit."].compactMap { $0 }.joined(separator: "\n\n")
                    : category.limitsLabel + "\n\nMaximum packed weight: " + category.weightLabel,
                source: category == .parcel && !ownBox ? URL(string: parcel?.sourceURL ?? "") : category.source
            )
            Picker("Packaging category", selection: $category) {
                ForEach(ShippingCategory.allCases) { category in
                    Text(category.rawValue).tag(category)
                }
            }.pickerStyle(.segmented)
            if category == .parcel {
                Picker("Packaging type", selection: $ownBox) {
                    Text("My own box").tag(true)
                    Text("Flat-rate box").tag(false)
                }.pickerStyle(.segmented)
            }
            if category == .parcel && !ownBox {
                Picker("Flat-rate box", selection: Binding(
                    get: { parcel?.id ?? "" }, set: { parcelID = $0 }
                )) {
                    ForEach(canadaPostPackages) { package in
                        Text(package.name).tag(package.id)
                    }
                }.pickerStyle(.menu)
            }
            HStack {
                Spacer(minLength: 4)
                ShippingEstimateButton(carrier: .canadaPost,
                                       kind: category == .parcel
                                           ? (ownBox ? "Parcel" : ShippingPostage.kind(for: parcel?.id ?? ""))
                                           : (category == .letter ? "Lettermail" : "Oversized"),
                                       compact: true)
            }
            if category != .parcel || ownBox {
                Button("Adjust dimensions", systemImage: "slider.horizontal.3") { adjusting = true }
            }

        }
        .fullScreenCover(isPresented: $adjusting) {
            DimensionEditor(size: sizeBinding, category: category)
        }
        .onChange(of: currentDimensions, initial: true) { _, value in dimensions = value }
        .onChange(of: selectedPackage?.id, initial: true) { _, _ in
            guard let package = selectedPackage, package.carrier == ShippingCarrier.canadaPost.rawValue else { return }
            if canadaPostPackages.contains(where: { $0.id == package.id }) {
                category = .parcel
                ownBox = false
                parcelID = package.id
            } else {
                let name = package.name.lowercased()
                category = name.contains("oversiz") ? .oversized : (name.contains("lettermail") || name.contains("standard") ? .letter : .parcel)
                ownBox = true
                sizeBinding.wrappedValue = package.dimensions
            }
        }
    }
}

private struct CarrierPanelHeader: View {
    let carrier: ShippingCarrier
    let reset: () -> Void
    let canReset: Bool
    let details: String
    let source: URL?
    @State private var showDetails = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: reset) {
                Image(systemName: "arrow.counterclockwise")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Reset placement")
            .disabled(!canReset)
            CarrierBrand(carrier: carrier)
                .frame(maxWidth: .infinity)
            Button {
                showDetails = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Size details for \(carrier.rawValue)")
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showDetails) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        CarrierBrand(carrier: carrier)
                        Text(details)
                        if let source {
                            Link("Packaging source", destination: source)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .background(Color(red: 0.15, green: 0.25, blue: 0.33).ignoresSafeArea())
                .navigationTitle("Size details")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showDetails = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
