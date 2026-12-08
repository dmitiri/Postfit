import SwiftUI
#if os(iOS)
import UIKit
#endif

private let savedMeasurementsAccent = Color(red: 0, green: 0.77, blue: 0.94)

private enum SavedMeasurementsFilter: String, CaseIterable, Identifiable {
    case recents = "Recents"
    case ready = "Ready for Shipping"
    case inTransit = "In Transit"
    case delivered = "Delivered"

    var id: String { rawValue }

    var status: SavedShippingStatus? {
        switch self {
        case .recents: nil
        case .ready: .ready
        case .inTransit: .inTransit
        case .delivered: .delivered
        }
    }
}

private enum SavedMeasurementsSort: String, CaseIterable, Identifiable {
    case recent = "Recent"
    case largest = "Largest"
    case name = "Name A–Z"

    var id: String { rawValue }
}

private enum SavedMeasurementsUnit: String, CaseIterable, Identifiable {
    case centimetres = "cm"
    case inches = "in"

    var id: String { rawValue }

    func value(from centimetres: Double) -> Double {
        self == .centimetres ? centimetres : centimetres / 2.54
    }
}

struct SavedMeasurementsView: View {
    let savedMeasurements: SavedMeasurements
    let shipments: ShipmentStore
    @State private var editingShipment: TrackedShipment?
    let saveFeedback: Bool
    let useMeasurement: (SavedMeasurement) -> Void
    let requestDelete: (SavedMeasurement) -> Void
    let measureObject: () -> Void
    let dismissSaveFeedback: () -> Void

    @State private var searchText = ""
    @State private var showSavedToast = false
    @State private var actionToast: String?
    @State private var actionToastToken = UUID()
    @State private var deletedMeasurement: SavedMeasurement?
    @State private var showManualAdd = false
    @State private var selectedFilter: SavedMeasurementsFilter = .recents
    @State private var sort: SavedMeasurementsSort = .recent
    @State private var unit: SavedMeasurementsUnit = .centimetres

    private var filteredItems: [SavedMeasurement] {
        let searchResults = savedMeasurements.items.filter { item in
            guard !searchText.isEmpty else { return true }
            return item.name.localizedCaseInsensitiveContains(searchText)
                || item.savedCarrier.rawValue.localizedCaseInsensitiveContains(searchText)
        }

        let filteredItems = searchResults.filter { item in
            selectedFilter.status.map { item.status == $0 } ?? true
        }

        return filteredItems.sorted { lhs, rhs in
            if sort == .recent { return lhs.date > rhs.date }
            if lhs.pinned != rhs.pinned { return lhs.pinned }

            switch sort {
            case .recent:
                return lhs.date > rhs.date
            case .largest:
                return lhs.dimensions.volume > rhs.dimensions.volume
            case .name:
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SavedMeasurementsHeader {
                    showManualAdd = true
                }

                NavigationLink {
                    MyShipmentsView(store: shipments)
                } label: {
                    HStack {
                        Label("Tracked packages", systemImage: "shippingbox")
                        Spacer()
                        Text(shipments.active.count.formatted()).monospacedDigit()
                        Image(systemName: "chevron.right")
                    }
                    .padding(16)
                    .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)

                if savedMeasurements.items.isEmpty {
                    SavedMeasurementsEmptyState(
                        measureObject: measureObject,
                        addMeasurement: { showManualAdd = true }
                    )
                } else {
                    if savedMeasurements.items.count >= 2 {
                        SavedMeasurementsSearchField(searchText: $searchText)
                    }

                    SavedMeasurementsControls(
                        selectedFilter: $selectedFilter,
                        sort: $sort,
                        unit: $unit
                    )

                    SavedMeasurementsList(
                        items: filteredItems,
                        savedMeasurements: savedMeasurements,
                        useMeasurement: { item in
                            provideLightHaptic()
                            useMeasurement(item)
                            showActionToast("Measurement ready")
                        },
                        addTracking: { item in
                            var shipment = TrackedShipment.blank
                            shipment.label = item.name
                            shipment.carrierName = ShippingCarrier(rawValue: item.savedCarrier.rawValue)?.rawValue ?? shipment.carrierName
                            shipment.measurementID = item.id
                            shipment.measurementDimensions = item.dimensions
                            editingShipment = shipment
                        },
                        deleteMeasurement: deleteMeasurement,
                        addMeasurement: { showManualAdd = true },
                        togglePin: { item in
                            provideLightHaptic()
                            let willBePinned = !item.pinned
                            savedMeasurements.togglePin(item)
                            showActionToast(willBePinned ? "Measurement pinned" : "Measurement unpinned")
                        },
                        unit: unit
                    )
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PackagingAppearance.background.ignoresSafeArea())
        .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .overlay(alignment: .top) {
            if showSavedToast {
                Label("Measurement saved", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .foregroundStyle(.black)
                    .background(savedMeasurementsAccent, in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .overlay(alignment: .top) {
            if let actionToast {
                SavedMeasurementsActionToast(message: actionToast)
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .overlay(alignment: .bottom) {
            if let deletedMeasurement {
                SavedMeasurementUndoToast {
                    withAnimation {
                        _ = savedMeasurements.restore(deletedMeasurement)
                        self.deletedMeasurement = nil
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task(id: saveFeedback) {
            guard saveFeedback else { return }

            withAnimation {
                showSavedToast = true
            }

            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }

            withAnimation {
                showSavedToast = false
            }
            dismissSaveFeedback()
        }
        .task(id: actionToastToken) {
            guard actionToast != nil else { return }

            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }

            withAnimation {
                actionToast = nil
            }
        }
        .task(id: deletedMeasurement?.id) {
            guard let deletedMeasurement else { return }

            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, self.deletedMeasurement?.id == deletedMeasurement.id else { return }

            withAnimation {
                self.deletedMeasurement = nil
            }
        }
        .sheet(isPresented: $showManualAdd) {
            SavedMeasurementManualSheet(savedMeasurements: savedMeasurements)
        }
        .sheet(item: $editingShipment) { ShipmentEditor(store: shipments, shipment: $0) }
        .modifier(SavedMeasurementsSwipeActionsContainer())
    }

    private func deleteMeasurement(_ item: SavedMeasurement) {
        provideLightHaptic()
        withAnimation {
            guard savedMeasurements.delete(item) else { return }
            deletedMeasurement = item
        }
    }

    private func showActionToast(_ message: String) {
        withAnimation {
            actionToast = message
            actionToastToken = UUID()
        }
    }

    private func provideLightHaptic() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
}

private struct SavedMeasurementsHeader: View {
    let addMeasurement: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Saved measurements")
                    .font(.title2.bold())
                Text("On this phone · ready for your next shipment")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: addMeasurement) {
                Image(systemName: "plus")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(PackagingAppearance.surface, in: Circle())
                    .overlay {
                        Circle().stroke(.white.opacity(0.12), lineWidth: 1)
                    }
            }
            .accessibilityLabel("Add measurement")
        }
    }
}

private struct SavedMeasurementsSearchField: View {
    @Binding var searchText: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search saved measurements", text: $searchText)
                .textInputAutocapitalization(.words)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(.white.opacity(0.1), lineWidth: 1)
        }
    }
}

private struct SavedMeasurementsControls: View {
    @Binding var selectedFilter: SavedMeasurementsFilter
    @Binding var sort: SavedMeasurementsSort
    @Binding var unit: SavedMeasurementsUnit

    var body: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SavedMeasurementsFilter.allCases) { filter in
                        Button(filter.rawValue) {
                            selectedFilter = filter
                            if filter == .recents { sort = .recent }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(selectedFilter == filter ? .black : .white.opacity(0.7))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            selectedFilter == filter ? savedMeasurementsAccent : .white.opacity(0.08),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().stroke(.white.opacity(selectedFilter == filter ? 0 : 0.1), lineWidth: 1)
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            .padding(.trailing, 8)

            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(SavedMeasurementsSort.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                Picker("Units", selection: $unit) {
                    ForEach(SavedMeasurementsUnit.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                    if sort != .recent {
                        Text(sort.rawValue)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(sort == .recent ? .white.opacity(0.75) : .black)
                .padding(.horizontal, sort == .recent ? 10 : 9)
                .frame(height: 36)
                .background(
                    sort == .recent ? .white.opacity(0.08) : savedMeasurementsAccent,
                    in: Capsule()
                )
            }
            .accessibilityLabel("Sort measurements")
            .accessibilityValue("\(sort.rawValue). Units: \(unit.rawValue)")
        }
    }
}

private struct SavedMeasurementsList: View {
    let items: [SavedMeasurement]
    let savedMeasurements: SavedMeasurements
    let useMeasurement: (SavedMeasurement) -> Void
    let addTracking: (SavedMeasurement) -> Void
    let deleteMeasurement: (SavedMeasurement) -> Void
    let addMeasurement: () -> Void
    let togglePin: (SavedMeasurement) -> Void
    let unit: SavedMeasurementsUnit

    var body: some View {
        if items.isEmpty {
            SavedMeasurementsNoResults(addMeasurement: addMeasurement)
        } else {
            LazyVStack(spacing: 14) {
                ForEach(items) { item in
                    SavedMeasurementCard(
                        item: item,
                        rename: { name in
                            savedMeasurements.rename(item, to: name)
                        },
                        updateCarrier: { carrier in
                            savedMeasurements.updateCarrier(item, to: carrier)
                        },
                        duplicate: {
                            savedMeasurements.duplicate(item)
                        },
                        delete: {
                            deleteMeasurement(item)
                        },
                        togglePin: {
                            togglePin(item)
                        },
                        useMeasurement: {
                            useMeasurement(item)
                        },
                        updateStatus: { savedMeasurements.updateStatus(item, to: $0) },
                        updateWeight: { savedMeasurements.updateWeight(item, grams: $0) },
                        updateService: { savedMeasurements.updateService(item, to: $0) },
                        addTracking: { addTracking(item) },
                        unit: unit
                    )
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            deleteMeasurement(item)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            togglePin(item)
                        } label: {
                            Label(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin")
                        }
                        .tint(.orange)

                        Button {
                            savedMeasurements.duplicate(item)
                        } label: {
                            Label("Duplicate", systemImage: "plus.square.on.square")
                        }
                        .tint(savedMeasurementsAccent)
                    }
                }
            }
        }
    }
}

private struct SavedMeasurementsEmptyState: View {
    let measureObject: () -> Void
    let addMeasurement: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "bookmark")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(savedMeasurementsAccent)

            VStack(spacing: 6) {
                Text("No saved measurements yet")
                    .font(.title3.bold())
                Text("Save dimensions here for quick reuse on future shipments.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Measure an object", action: measureObject)
                .buttonStyle(SavedPrimaryPillButtonStyle())
                .padding(.top, 2)

            Button("Add measurement manually", systemImage: "plus", action: addMeasurement)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(savedMeasurementsAccent)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 42)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }
}

private struct SavedMeasurementsNoResults: View {
    let addMeasurement: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(savedMeasurementsAccent)

            Text("No matching measurements")
                .font(.headline)

            Text("Try another search or filter, or add a measurement manually.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Add measurement manually", systemImage: "plus", action: addMeasurement)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(savedMeasurementsAccent)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}

private struct SavedMeasurementCard: View {
    let item: SavedMeasurement
    let rename: (String) -> Void
    let updateCarrier: (SavedMeasurementCarrier) -> Void
    let duplicate: () -> Void
    let delete: () -> Void
    let togglePin: () -> Void
    let useMeasurement: () -> Void
    let updateStatus: (SavedShippingStatus) -> Void
    let updateWeight: (Double?) -> Void
    let updateService: (String) -> Void
    let addTracking: () -> Void
    let unit: SavedMeasurementsUnit

    @State private var showingServices = false
    @State private var editingWeight = false
    @State private var weightText = ""
    @AppStorage("shipping.destinationCountry") private var destinationCountry = "CA"
    @State private var isRenaming = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SavedMeasurementCardTitle(
                name: item.name,
                rename: beginRenaming,
                duplicate: duplicate,
                delete: delete,
                pinned: item.pinned,
                togglePin: togglePin
            )

            SavedMeasurementCardDetails(
                dimensions: item.dimensions,
                padding: item.padding,
                date: item.date,
                unit: unit
            )

            HStack(alignment: .center, spacing: 12) {
                Menu {
                    ForEach(SavedMeasurementCarrier.allCases) { carrier in
                        Button {
                            updateCarrier(carrier)
                        } label: {
                            if carrier == item.savedCarrier {
                                Label(carrier.rawValue, systemImage: "checkmark")
                            } else {
                                Text(carrier.rawValue)
                            }
                        }
                    }
                } label: {
                    Label(item.savedCarrier.rawValue, systemImage: "tag")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.18), in: Capsule())
                        .overlay {
                            Capsule().stroke(.white.opacity(0.12), lineWidth: 1)
                        }
                }
                .accessibilityLabel("Carrier: \(item.savedCarrier.rawValue)")

                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Menu {
                    Picker("Shipping status", selection: Binding(
                        get: { item.status },
                        set: { updateStatus($0) }
                    )) {
                        ForEach(SavedShippingStatus.allCases) { status in
                            Text(status.rawValue).tag(status)
                        }
                    }
                } label: {
                    Label(item.status.rawValue, systemImage: statusIcon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 36)
                        .background(statusColor.opacity(0.15), in: Capsule())
                }
                .accessibilityLabel("Shipping status: \(item.status.rawValue)")
                .accessibilityHint("Change the status manually")
                Button("Preview", systemImage: "arkit", action: useMeasurement)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(savedMeasurementsAccent.opacity(0.15), in: Capsule())
                    .foregroundStyle(savedMeasurementsAccent)
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                Button("Add tracking", systemImage: "shippingbox", action: addTracking)
                Spacer(minLength: 0)
                Button {
                    weightText = item.estimatedWeightGrams.map { $0.formatted(.number.grouping(.never)) } ?? ""
                    editingWeight = true
                } label: {
                    Label(item.estimatedWeightGrams.map { "Est. weight: \($0.formatted()) g" }
                          ?? "Est. parcel weight", systemImage: "scalemass")
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(savedMeasurementsAccent)

            if postageKind == "Parcel" || estimateCarrier != .canadaPost || selectedFlatRate != nil {
                Button { showingServices = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Shipping service").font(.caption).foregroundStyle(.secondary)
                            Text(selectedFlatRate?.name ?? selectedService).font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .padding(12)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            } else {
                Label(postageKind, systemImage: "envelope").font(.subheadline)
            }

            ShippingEstimateButton(carrier: estimateCarrier, kind: selectedFlatRate.map { ShippingPostage.kind(for: $0.id) } ?? postageKind,
                                   initialGrams: item.estimatedWeightGrams,
                                   packedDimensions: packedSize,
                                   initialParcelService: selectedService,
                                   onParcelServiceChange: updateService)
            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text("Estimated shipping · " + estimateCarrier.rawValue).font(.caption).foregroundStyle(.secondary)
                Text(costLabel).font(.title3.bold()).foregroundStyle(.green)
                if item.estimatedWeightGrams != nil {
                    if selectedFlatRate != nil {
                        Text("Postage included · CAD · before tax").font(.caption2).foregroundStyle(.secondary)
                    } else if domesticParcel != nil {
                        Text("Regular Parcel · Canada-wide base range · tax, fuel and handling extra")
                            .font(.caption2).foregroundStyle(.secondary)
                    } else if domesticPostage != nil {
                        Text("CAD · Canada domestic · before tax · estimate only")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(item.status == .ready ? Color.white.opacity(0.1) : Color.green.opacity(0.75),
                        lineWidth: item.status == .ready ? 1 : 1.5)
        }
        .sheet(isPresented: $showingServices) {
            NavigationStack {
                List {
                    Section("Choose a service (Packaging not included)") {
                        ForEach(serviceOptions, id: \.self) { service in
                            Button { updateService(service) } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: selectedService == service ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(savedMeasurementsAccent)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(service).font(.headline).foregroundStyle(.primary)
                                        Text(serviceDeliveryTime(service))
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text(servicePrice(service)).font(.title3.bold()).foregroundStyle(.green)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedService == service ? .isSelected : [])
                        }
                    }
                    .listRowBackground(PackagingAppearance.surface)
                    if estimateCarrier == .canadaPost {
                        Section {
                            ForEach(CarrierPackaging.flatRateBoxes) { supply in
                                VStack(alignment: .leading, spacing: 8) {
                                    Button { updateService(supply.id) } label: {
                                        HStack(alignment: .top, spacing: 12) {
                                            Image(systemName: selectedService == supply.id ? "largecircle.fill.circle" : "circle")
                                                .foregroundStyle(savedMeasurementsAccent)
                                            VStack(alignment: .leading, spacing: 6) {
                                                Text(supply.name).font(.headline)
                                                Text(supply.sizeLabel).font(.subheadline)
                                                Text("Postage included · up to 5 kg").font(.caption).foregroundStyle(.secondary)
                                                Text(servicePrice(supply.id)).font(.title3.bold()).foregroundStyle(.green)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!flatRateFits(supply))
                                    if !flatRateFits(supply) {
                                        Text("Requires a Canadian destination, a fitting item and packed weight up to 5 kg.")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    NavigationLink("Preview box") {
                                        SupplyCameraDetails(supply: supply, carrier: .canadaPost)
                                            .padding()
                                            .background(PackagingAppearance.background)
                                            .navigationTitle(supply.name)
                                    }
                                }
                                .padding(.vertical, 8)
                            }
                        } header: {
                            Text("Flat-rate boxes · Postage included")
                        } footer: {
                            Text(CarrierPackaging.flatRatePaddingAdvice)
                        }
                        .listRowBackground(PackagingAppearance.surface)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(PackagingAppearance.background)
                .navigationTitle("Shipping service")
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingServices = false }
                } }
            }
        }
        .alert("Estimated packed weight", isPresented: $editingWeight) {
            TextField("Weight in grams", text: $weightText)
                .keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) { }
            Button("Save") { updateWeight(parsedWeight) }
                .disabled(parsedWeight == nil)
            Button("Clear", role: .destructive) { updateWeight(nil) }
        } message: {
            Text("Include the box, envelope and protective material.")
        }
        .alert("Rename measurement", isPresented: $isRenaming) {
            TextField("Parcel name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                rename(name)
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Give this saved measurement a name you’ll recognize.")
        }
    }

    private var statusColor: Color {
        switch item.status {
        case .ready: .orange
        case .inTransit: .yellow
        case .delivered: .green
        }
    }

    private var statusIcon: String {
        switch item.status {
        case .ready: "shippingbox"
        case .inTransit: "truck.box"
        case .delivered: "checkmark.circle.fill"
        }
    }

    private var parsedWeight: Double? {
        guard let value = Double(weightText.replacingOccurrences(of: ",", with: ".")),
              value.isFinite, value > 0 else { return nil }
        return value
    }

    private var postageKind: String {
        let size = Dimensions(length: item.dimensions.length + 2 * item.padding,
                              width: item.dimensions.width + 2 * item.padding,
                              height: item.dimensions.height + 2 * item.padding)
        let grams = item.estimatedWeightGrams ?? 0
        if grams <= 50, ShippingLimits.withinMaximum(size, category: .letter) { return "Lettermail" }
        if grams <= 500, ShippingLimits.withinMaximum(size, category: .oversized) { return "Oversized" }
        return "Parcel"
    }

    // Custom measurements use the same Canada Post default as the shipping sheet.
    private var estimateCarrier: ShippingCarrier {
        ShippingCarrier(rawValue: item.savedCarrier.rawValue) ?? .canadaPost
    }

    private var packedSize: Dimensions {
        Dimensions(length: item.dimensions.length + 2 * item.padding,
                   width: item.dimensions.width + 2 * item.padding,
                   height: item.dimensions.height + 2 * item.padding)
    }

    private func serviceDeliveryTime(_ service: String) -> String {
        switch service {
        case "Regular Parcel": "1–2 weeks"
        case "Expedited Parcel": "3 days–1 week"
        case "Xpresspost": "1–3 days"
        case "Priority": "Overnight–1 day"
        default: "Delivery timing depends on the shipping route."
        }
    }

    private var serviceOptions: [String] {
        switch estimateCarrier {
        case .canadaPost: ["Regular Parcel", "Expedited Parcel", "Xpresspost", "Priority"]
        case .ups: ["UPS Standard", "UPS Expedited", "UPS Express"]
        case .purolator: ["Purolator Ground", "Purolator Express"]
        }
    }

    private func flatRateFits(_ supply: CarrierSupply) -> Bool {
        guard destinationCountry == "CA", let package = supply.package else { return false }
        return (item.estimatedWeightGrams ?? 0) <= 5_000 &&
            FitCalculator.assess(object: item.dimensions, package: package.dimensions, padding: item.padding)?.fits == true
    }

    private var selectedFlatRate: CarrierSupply? {
        guard estimateCarrier == .canadaPost else { return nil }
        return CarrierPackaging.flatRateBoxes.first { $0.id == item.parcelService }
    }

    private var selectedService: String {
        if let box = selectedFlatRate { return box.id }
        if let service = item.parcelService, serviceOptions.contains(service) { return service }
        return serviceOptions.first ?? "Choose service"
    }

    private func servicePrice(_ service: String) -> String {
        if let supply = CarrierPackaging.flatRateBoxes.first(where: { $0.id == service }) {
            guard flatRateFits(supply) else { return "Not available for this shipment" }
            let amount = ShippingPostage.estimate(kind: ShippingPostage.kind(for: service),
                country: "CA", grams: item.estimatedWeightGrams ?? 1, documents: false)
            return amount.map { $0.formatted(.currency(code: "CAD")) } ?? "Check packed weight"
        }
        guard let grams = item.estimatedWeightGrams else { return "Enter weight first" }
        if estimateCarrier == .canadaPost, service == "Regular Parcel", destinationCountry == "CA" {
            return DomesticParcelEstimate.estimate(grams: grams, length: packedSize.length,
                                                   width: packedSize.width, height: packedSize.height)?.label
                ?? "No estimate for this size or weight"
        }
        return DemoShippingEstimate.label(service: service, country: destinationCountry,
                                          grams: grams, size: packedSize)
            ?? "Check packed size and weight"

    }

    private var domesticPostage: Double? {
        guard estimateCarrier == .canadaPost, destinationCountry == "CA",
              let grams = item.estimatedWeightGrams else { return nil }
        return ShippingPostage.estimate(kind: postageKind, country: "CA", grams: grams, documents: false)
    }

    private var domesticParcel: DomesticParcelEstimate.Estimate? {
        guard estimateCarrier == .canadaPost, destinationCountry == "CA",
              postageKind == "Parcel", selectedService == "Regular Parcel", let grams = item.estimatedWeightGrams else { return nil }
        return DomesticParcelEstimate.estimate(
            grams: grams,
            length: item.dimensions.length + 2 * item.padding,
            width: item.dimensions.width + 2 * item.padding,
            height: item.dimensions.height + 2 * item.padding
        )
    }

    private var costLabel: String {
        if let box = selectedFlatRate { return servicePrice(box.id) }
        guard item.estimatedWeightGrams != nil else { return "Enter weight first to see an estimate" }
        if let amount = domesticPostage { return "Around " + amount.formatted(.currency(code: "CAD")) }
        if let estimate = domesticParcel { return estimate.label }
        if postageKind == "Parcel" || estimateCarrier != .canadaPost || selectedFlatRate != nil { return servicePrice(selectedService) }
        return "No offline estimate for this shipment"
    }

    private func beginRenaming() {
        name = item.name
        isRenaming = true
    }
}

private struct SavedMeasurementCardTitle: View {
    let name: String
    let rename: () -> Void
    let duplicate: () -> Void
    let delete: () -> Void
    let pinned: Bool
    let togglePin: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if pinned {
                Image(systemName: "pin.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(savedMeasurementsAccent)
                    .accessibilityLabel("Pinned")
            }

            Text(name)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .layoutPriority(1)

            Spacer()

            Menu {
                Button("Rename", systemImage: "pencil", action: rename)
                Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate)
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin", action: togglePin)
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.06), in: Circle())
            }
            .accessibilityLabel("More options for \(name)")
        }
    }
}

private struct SavedMeasurementCardDetails: View {
    let dimensions: Dimensions
    let padding: Double
    let date: Date
    let unit: SavedMeasurementsUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SavedMeasurementFormatter.dimensions(dimensions, unit: unit))
                .font(.headline.weight(.semibold))
                .monospacedDigit()
            Text("Padding \(SavedMeasurementFormatter.number(unit.value(from: padding))) \(unit.rawValue) per side · \(date, format: .dateTime.month(.abbreviated).day().year())")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private enum SavedMeasurementField: Hashable {
    case name
    case length
    case width
    case height
    case padding
}

private struct SavedMeasurementManualSheet: View {

    let savedMeasurements: SavedMeasurements

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: SavedMeasurementField?
    @State private var name = ""
    @State private var length = ""
    @State private var width = ""
    @State private var height = ""
    @State private var padding = "0.0"
    @State private var carrier: SavedMeasurementCarrier = .custom

    private var dimensions: Dimensions? {
        guard let length = number(length), let width = number(width), let height = number(height) else {
            return nil
        }

        let dimensions = Dimensions(length: length, width: width, height: height)
        return dimensions.valid ? dimensions : nil
    }

    private var validInput: Bool {
        guard let padding = number(padding) else { return false }
        return dimensions != nil && (0...100).contains(padding)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Create a saved measurement for quick reuse on future shipments.")
                        .font(.callout)
                        .foregroundStyle(.secondary)

                    SavedMeasurementTextField(
                        title: "Name",
                        text: $name,
                        unit: nil,
                        focusedField: $focusedField,
                        field: .name,
                        nextField: .length
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Dimensions")
                            .font(.headline)
                        SavedMeasurementTextField(title: "Length", text: $length, unit: "cm", focusedField: $focusedField, field: .length, nextField: .width)
                        SavedMeasurementTextField(title: "Width", text: $width, unit: "cm", focusedField: $focusedField, field: .width, nextField: .height)
                        SavedMeasurementTextField(title: "Height", text: $height, unit: "cm", focusedField: $focusedField, field: .height, nextField: .padding)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Packing")
                            .font(.headline)
                        SavedMeasurementTextField(title: "Padding per side", text: $padding, unit: "cm", focusedField: $focusedField, field: .padding, nextField: nil)

                        Picker("Tag", selection: $carrier) {
                            ForEach(SavedMeasurementCarrier.allCases) { carrier in
                                Text(carrier.rawValue).tag(carrier)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    Button("Save measurement", action: save)
                        .buttonStyle(SavedPrimaryPillButtonStyle())
                        .disabled(!validInput)
                }
                .padding(20)
            }
            .background(PackagingAppearance.background)
            .navigationTitle("Add measurement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func number(_ value: String) -> Double? {
        Double(value.replacingOccurrences(of: ",", with: "."))
    }

    private func save() {
        guard let dimensions, let padding = number(padding) else { return }
        guard savedMeasurements.save(name: name, dimensions: dimensions, padding: padding, carrier: carrier) else { return }
        dismiss()
    }
}

private struct SavedMeasurementTextField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    let unit: String?
    let focusedField: FocusState<SavedMeasurementField?>.Binding
    let field: SavedMeasurementField
    let nextField: SavedMeasurementField?

    var body: some View {
        HStack(spacing: 12) {
            TextField(title, text: $text)
                .focused(focusedField, equals: field)
                .textFieldStyle(.roundedBorder)
                .submitLabel(nextField == nil ? .done : .next)
                .onSubmit {
                    focusedField.wrappedValue = nextField
                }
                #if os(iOS)
                .keyboardType(unit == nil ? .default : .decimalPad)
                #endif

            if let unit {
                Text(unit)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, alignment: .trailing)
            }
        }
    }
}

private struct SavedMeasurementsActionToast: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(savedMeasurementsAccent, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct SavedMeasurementUndoToast: View {
    let undo: () -> Void

    var body: some View {
        Button(action: undo) {
            HStack(spacing: 8) {
                Text("Measurement deleted")
                Text("·")
                    .foregroundStyle(.secondary)
                Text("Undo")
                    .fontWeight(.bold)
                    .foregroundStyle(savedMeasurementsAccent)
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(PackagingAppearance.surface, in: Capsule())
            .overlay {
                Capsule().stroke(.white.opacity(0.12), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Measurement deleted. Undo")
    }
}

private struct SavedPrimaryPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.bold())
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(savedMeasurementsAccent.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

private struct SavedCompactUseButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.bold())
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(savedMeasurementsAccent.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
    }
}

private struct SavedMeasurementsSwipeActionsContainer: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
            content.swipeActionsContainer()
        } else {
            content
        }
    }
}

private enum SavedMeasurementFormatter {
    static func dimensions(_ dimensions: Dimensions, unit: SavedMeasurementsUnit) -> String {
        [dimensions.length, dimensions.width, dimensions.height]
            .map { number(unit.value(from: $0)) }
            .joined(separator: " × ") + " \(unit.rawValue)"
    }

    nonisolated static func number(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
