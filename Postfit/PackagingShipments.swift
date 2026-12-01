import SwiftUI
import Observation

/// A tracking number the person saved. Postfit doesn't fetch carrier status; tracking opens the
/// carrier's official page. Live status fields can be added here once a carrier integration exists.
struct TrackedShipment: Codable, Identifiable, Equatable {
    var id = UUID()
    var carrierName: String
    var number: String
    var label = ""
    var added = Date()
    var archived = false
    var measurementID: UUID?
    var measurementDimensions: Dimensions?

    var carrier: ShippingCarrier { ShippingCarrier(rawValue: carrierName) ?? .canadaPost }
    var title: String { label.isEmpty ? "\(carrier.rawValue) package" : label }
}

extension ShippingCarrier {
    /// Official public tracking pages, each of which accepts the tracking number in the link.
    func trackingURL(for number: String) -> URL? {
        guard let pin = number.addingPercentEncoding(withAllowedCharacters: .alphanumerics), !pin.isEmpty else { return nil }
        switch self {
        case .canadaPost: return URL(string: "https://www.canadapost-postescanada.ca/track-reperage/en#/details/\(pin)")
        case .ups: return URL(string: "https://www.ups.com/track?tracknum=\(pin)")
        case .purolator: return URL(string: "https://www.purolator.com/en/shipping/tracker?pin=\(pin)")
        }
    }

    var trackingHost: String {
        switch self {
        case .canadaPost: "canadapost.ca"
        case .ups: "ups.com"
        case .purolator: "purolator.com"
        }
    }

    /// Tracking numbers are shown with spaces on receipts; carriers expect them without.
    static func normalizedTracking(_ raw: String) -> String {
        raw.uppercased().filter { !$0.isWhitespace }
    }

    /// Only well-known patterns: UPS numbers start with 1Z; Canada Post international
    /// and registered items are two letters, nine digits and CA.
    static func likelyCarrier(for number: String) -> ShippingCarrier? {
        let n = normalizedTracking(number)
        if n.count == 18, n.hasPrefix("1Z") { return .ups }
        if n.count == 13, n.hasSuffix("CA"), n.prefix(2).allSatisfy(\.isLetter),
           n.dropFirst(2).prefix(9).allSatisfy(\.isNumber) { return .canadaPost }
        return nil
    }
}

/// Locally stored tracking numbers, kept beside saved measurements in Application Support.
@MainActor @Observable final class ShipmentStore {
    private(set) var shipments: [TrackedShipment] = []
    var error: String?
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Postfit/shipments.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { shipments = try JSONDecoder().decode([TrackedShipment].self, from: Data(contentsOf: url)) }
        catch { self.error = "Your shipments could not be read. Your file has been kept." }
    }

    var active: [TrackedShipment] { shipments.filter { !$0.archived } }
    var archived: [TrackedShipment] { shipments.filter(\.archived) }

    func isDuplicate(_ shipment: TrackedShipment) -> Bool {
        shipments.contains { $0.id != shipment.id && $0.carrierName == shipment.carrierName && $0.number == shipment.number }
    }

    @discardableResult func save(_ shipment: TrackedShipment) -> Bool {
        var next = shipments
        if let index = next.firstIndex(where: { $0.id == shipment.id }) { next[index] = shipment } else { next.insert(shipment, at: 0) }
        return persist(next)
    }

    func setArchived(_ shipment: TrackedShipment, _ archived: Bool) {
        var updated = shipment
        updated.archived = archived
        save(updated)
    }

    @discardableResult func delete(_ shipment: TrackedShipment) -> Bool { persist(shipments.filter { $0.id != shipment.id }) }

    private func persist(_ next: [TrackedShipment]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
            shipments = next
            error = nil
            return true
        } catch {
            self.error = "Could not save your shipments. Please try again."
            return false
        }
    }
}

// MARK: - Tracking action

/// Copies the number, then opens the carrier's tracking page, so it can be pasted if the page asks.
struct TrackAction {
    let openURL: OpenURLAction
    @Binding var toast: String?

    func callAsFunction(_ shipment: TrackedShipment) {
        UIPasteboard.general.string = shipment.number
        guard let url = shipment.carrier.trackingURL(for: shipment.number) else { return }
        toast = "Tracking number copied · opening \(shipment.carrier.trackingHost)"
        openURL(url)
    }

    func copy(_ shipment: TrackedShipment) {
        UIPasteboard.general.string = shipment.number
        toast = "Tracking number copied"
    }
}

/// A short floating confirmation that fades out after a few seconds.
struct ToastModifier: ViewModifier {
    @Binding var message: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let message {
                Label(message, systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                    .padding(.top, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(3))
                        self.message = nil
                    }
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: message)
        .onChange(of: message) { _, value in
            if let value { AccessibilityNotification.Announcement(value).post() }
        }
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View { modifier(ToastModifier(message: message)) }

    /// Swipe left to archive or delete (delete still asks to confirm), swipe right to track.
    func shipmentSwipeActions(_ shipment: TrackedShipment, track: TrackAction,
                              toggleArchive: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(action: delete) { Label("Delete", systemImage: "trash") }
                .tint(.red)
            Button(action: toggleArchive) {
                Label(shipment.archived ? "Unarchive" : "Archive",
                      systemImage: shipment.archived ? "tray.and.arrow.up" : "archivebox")
            }
            .tint(.indigo)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if let dimensions = shipment.measurementDimensions {
                Label(dimensions.label, systemImage: "ruler").font(.subheadline)
                Text("Saved item dimensions · check final packaging").font(.caption).foregroundStyle(.secondary)
            }

            Button { track(shipment) } label: { Label("Track", systemImage: "arrow.up.forward") }
                .tint(PackagingAppearance.brand)
        }
    }
}

// MARK: - Pieces

struct CarrierMark: View {
    let carrier: ShippingCarrier
    var size: CGFloat = 40

    var body: some View {
        Image(carrier.logoAsset)
            .resizable()
            .scaledToFit()
            .padding(carrier == .purolator ? 4 : 7)
            .frame(width: size, height: size)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct ShipmentCard: View {
    let shipment: TrackedShipment
    let track: TrackAction
    let edit: () -> Void
    let toggleArchive: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CarrierMark(carrier: shipment.carrier)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shipment.title).font(.headline).lineLimit(2)
                    Text(shipment.carrier.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Menu {
                    Button("Copy Tracking Number", systemImage: "doc.on.doc") { track.copy(shipment) }
                    Button("Edit", systemImage: "pencil", action: edit)
                    Button(shipment.archived ? "Move to Active" : "Archive",
                           systemImage: shipment.archived ? "tray.and.arrow.up" : "archivebox", action: toggleArchive)
                    Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Options for \(shipment.title)")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Tracking number").font(.caption).foregroundStyle(.secondary)
                Text(shipment.number)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("Added \(shipment.added.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button { track(shipment) } label: {
                Label("Track on \(shipment.carrier.rawValue)", systemImage: "arrow.up.forward")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityHint("Copies the tracking number and opens \(shipment.carrier.trackingHost)")
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .shipmentSwipeActions(shipment, track: track, toggleArchive: toggleArchive, delete: delete)
    }
}

// MARK: - My Shipments

struct MyShipmentsView: View {
    let store: ShipmentStore
    @Environment(\.openURL) private var openURL
    @State private var showArchived = false
    @State private var editing: TrackedShipment?
    @State private var pendingDelete: TrackedShipment?
    @State private var toast: String?

    private var track: TrackAction { TrackAction(openURL: openURL, toast: $toast) }
    private var visible: [TrackedShipment] { showArchived ? store.archived : store.active }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label {
                    Text("Open the carrier's website to view the latest tracking information. Postfit does not currently retrieve live tracking updates.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "info.circle").foregroundStyle(PackagingAppearance.brand)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                if !store.archived.isEmpty {
                    Picker("Show", selection: $showArchived) {
                        Text("Active").tag(false)
                        Text("Archived").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                if visible.isEmpty {
                    ContentUnavailableView {
                        Label(showArchived ? "No archived packages" : "No packages yet", systemImage: "shippingbox")
                    } description: {
                        Text(showArchived
                             ? "Archive delivered packages to keep this list tidy."
                             : "Add a Canada Post, UPS or Purolator tracking number to keep it handy and open tracking in one tap.")
                    } actions: {
                        if !showArchived {
                            Button("Add Tracking Number", systemImage: "plus") { editing = .blank }
                                .buttonStyle(.glassProminent)
                        }
                    }
                    .padding(.vertical, 24)
                } else {
                    LazyVStack(spacing: 16) {
                        ForEach(visible) { shipment in
                            ShipmentCard(shipment: shipment, track: track,
                                         edit: { editing = shipment },
                                         toggleArchive: { store.setArchived(shipment, !shipment.archived) },
                                         delete: { pendingDelete = shipment })
                        }
                    }
                    Text("Swipe left on a package to archive or delete it, or right to track it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
            .padding(.bottom, 88)
        }
        .swipeActionsContainer()
        .background(PackagingAppearance.background.ignoresSafeArea())
        .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
        .navigationTitle("My Shipments")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Tracking Number", systemImage: "plus") { editing = .blank }
            }
        }
        .toast($toast)
        .onChange(of: store.archived.isEmpty) { _, empty in if empty { showArchived = false } }
        .sheet(item: $editing) { ShipmentEditor(store: store, shipment: $0) }
        .alert("Delete this tracking number?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { shipment in
            Button("Delete", role: .destructive) { store.delete(shipment); pendingDelete = nil }
            Button("Cancel", role: .cancel) {}
        } message: { shipment in
            Text("\(shipment.title) (\(shipment.number)) will be removed from Postfit. Your shipment with \(shipment.carrier.rawValue) isn't affected.")
        }
        .alert("Shipment error", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}

extension TrackedShipment {
    static var blank: TrackedShipment {
        let preferred = UserDefaults.standard.string(forKey: "shipping.preferredCarrier") ?? ShippingCarrier.canadaPost.rawValue
        return TrackedShipment(carrierName: preferred, number: "")
    }
}

// MARK: - Editor

struct ShipmentEditor: View {
    let store: ShipmentStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TrackedShipment
    @FocusState private var numberFocused: Bool
    private let isNew: Bool

    init(store: ShipmentStore, shipment: TrackedShipment) {
        self.store = store
        isNew = !store.shipments.contains { $0.id == shipment.id }
        _draft = State(initialValue: shipment)
    }

    private var cleaned: TrackedShipment {
        var shipment = draft
        shipment.number = ShippingCarrier.normalizedTracking(draft.number)
        shipment.label = String(draft.label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        return shipment
    }
    private var duplicate: Bool { !cleaned.number.isEmpty && store.isDuplicate(cleaned) }
    private var suggestion: ShippingCarrier? {
        guard let likely = ShippingCarrier.likelyCarrier(for: draft.number), likely != draft.carrier else { return nil }
        return likely
    }

    var body: some View {
        NavigationStack {
            Form {
                if let dimensions = draft.measurementDimensions {
                    Section("Saved measurement") {
                        Text(draft.label)
                        Text(dimensions.label).monospacedDigit()
                        Text("Item dimensions, not a confirmed packed size.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Carrier") {
                    Picker("Carrier", selection: $draft.carrierName) {
                        ForEach(ShippingCarrier.browsingOrder) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    HStack {
                        TextField("Tracking number", text: $draft.number)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .focused($numberFocused)
                        PasteButton(payloadType: String.self) { strings in
                            if let value = strings.first { draft.number = ShippingCarrier.normalizedTracking(value) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                    }
                } header: {
                    Text("Tracking number")
                } footer: {
                    if duplicate {
                        Label("You've already saved this \(draft.carrier.rawValue) tracking number.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    } else if let suggestion {
                        HStack(alignment: .firstTextBaseline) {
                            Text("This looks like a \(suggestion.rawValue) number.")
                            Button("Use \(suggestion.rawValue)") { draft.carrierName = suggestion.rawValue }
                                .font(.footnote.weight(.semibold))
                        }
                    } else {
                        Text("Find it on your receipt, label or shipping confirmation. Spaces are removed.")
                    }
                }
                Section {
                    TextField("e.g. Camera lens, Marketplace order", text: $draft.label)
                } header: {
                    Text("Label · optional")
                }
            }
            .scrollContentBackground(.hidden)
            .background(PackagingAppearance.background)
            .navigationTitle(isNew ? "Track a Package" : "Edit Package")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if store.save(cleaned) { dismiss() } }
                        .fontWeight(.semibold)
                        .disabled(cleaned.number.isEmpty || duplicate)
                }
            }
            .task { if isNew { numberFocused = true } }
        }
        .tint(PackagingAppearance.brand)
        .presentationBackground(PackagingAppearance.background)
        .alert("Could not save shipment", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .presentationDetents([.medium, .large])
    }
}
