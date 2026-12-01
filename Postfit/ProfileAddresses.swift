import SwiftUI
import Observation

/// A saved sender or recipient address. Countries are ISO region codes, matching `shipping.destinationCountry`.
struct ShippingAddress: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case home = "Home", work = "Work", other = "Other"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .home: "house.fill"
            case .work: "briefcase.fill"
            case .other: "mappin"
            }
        }
    }

    var id = UUID()
    var kind = Kind.home
    var customLabel = ""
    var recipient = ""
    var street = ""
    var unit = ""
    var city = ""
    var region = ""
    var postalCode = ""
    var country = "CA"

    var title: String {
        let custom = customLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return kind == .other && !custom.isEmpty ? custom : kind.rawValue
    }
    var countryName: String { Locale.current.localizedString(forRegionCode: country) ?? country }
    var streetLine: String { unit.isEmpty ? street : "\(unit)-\(street)" }
    /// "Toronto, ON M5V 2T6", with the country added for addresses outside Canada.
    var locality: String {
        let cityRegion = [city, region].filter { !$0.isEmpty }.joined(separator: ", ")
        let line = [cityRegion, postalCode].filter { !$0.isEmpty }.joined(separator: " ")
        return country == "CA" ? line : [line, countryName].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Keys shared with the shipping estimate, so choosing a default address prefills it.
enum ShippingDefaultsKeys {
    static let originPostal = "shipping.originPostal"
    static let destinationCountry = "shipping.destinationCountry"
    static let destinationPostal = "shipping.destinationPostal"
    static let originAddressID = "profile.originAddressID"
    static let destinationAddressID = "profile.destinationAddressID"
}

/// Locally stored address book, kept beside saved measurements in Application Support.
@MainActor @Observable final class AddressBook {
    private(set) var addresses: [ShippingAddress] = []
    var error: String?
    private let url: URL
    private let defaults = UserDefaults.standard

    private(set) var originID: UUID?
    private(set) var destinationID: UUID?

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Postfit/addresses.json")) {
        self.url = url
        originID = defaults.string(forKey: ShippingDefaultsKeys.originAddressID).flatMap { UUID(uuidString: $0) }
        destinationID = defaults.string(forKey: ShippingDefaultsKeys.destinationAddressID).flatMap { UUID(uuidString: $0) }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { addresses = try JSONDecoder().decode([ShippingAddress].self, from: Data(contentsOf: url)) }
        catch { self.error = "Saved addresses could not be read. Your file has been kept." }
    }

    var origin: ShippingAddress? { addresses.first { $0.id == originID } }
    var destination: ShippingAddress? { addresses.first { $0.id == destinationID } }

    @discardableResult func save(_ address: ShippingAddress) -> Bool {
        var next = addresses
        if let index = next.firstIndex(where: { $0.id == address.id }) { next[index] = address } else { next.append(address) }
        guard persist(next) else { return false }
        syncDefaults()
        return true
    }

    @discardableResult func delete(_ address: ShippingAddress) -> Bool {
        guard persist(addresses.filter { $0.id != address.id }) else { return false }
        if originID == address.id { setOriginID(nil) }
        if destinationID == address.id { setDestinationID(nil) }
        return true
    }

    /// Shipping estimates always ship from Canada, so only Canadian addresses can be the sender.
    func setOrigin(_ address: ShippingAddress?) {
        guard address?.country ?? "CA" == "CA" else { return }
        setOriginID(address?.id)
        syncDefaults()
    }

    func setDestination(_ address: ShippingAddress?) {
        setDestinationID(address?.id)
        syncDefaults()
    }

    func removeAll() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        addresses = []
        setOriginID(nil)
        setDestinationID(nil)
    }

    private func setOriginID(_ id: UUID?) {
        originID = id
        defaults.set(id?.uuidString, forKey: ShippingDefaultsKeys.originAddressID)
    }

    private func setDestinationID(_ id: UUID?) {
        destinationID = id
        defaults.set(id?.uuidString, forKey: ShippingDefaultsKeys.destinationAddressID)
    }

    /// Writes the chosen defaults into the existing shipping-estimate keys.
    private func syncDefaults() {
        if let origin { defaults.set(origin.postalCode, forKey: ShippingDefaultsKeys.originPostal) }
        if let destination {
            defaults.set(destination.country, forKey: ShippingDefaultsKeys.destinationCountry)
            defaults.set(destination.postalCode, forKey: ShippingDefaultsKeys.destinationPostal)
        }
    }

    private func persist(_ next: [ShippingAddress]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
            addresses = next
            error = nil
            return true
        } catch {
            self.error = "Could not save your addresses. Please try again."
            return false
        }
    }
}

// MARK: - Postal codes

enum PostalCodeFormat {
    static func compact(_ raw: String) -> String {
        raw.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Formats while typing: Canadian codes as A1A 1A1, US ZIPs as 12345-6789, others left as typed.
    static func formatted(_ raw: String, country: String) -> String {
        switch country {
        case "CA":
            let code = String(compact(raw).prefix(6))
            return code.count > 3 ? "\(code.prefix(3)) \(code.dropFirst(3))" : code
        case "US":
            let digits = String(raw.filter { $0.isASCII && $0.isNumber }.prefix(9))
            return digits.count > 5 ? "\(digits.prefix(5))-\(digits.dropFirst(5))" : digits
        default:
            return String(raw.uppercased().prefix(12))
        }
    }

    static func isValid(_ raw: String, country: String) -> Bool {
        switch country {
        case "CA": return isCanadian(raw)
        case "US":
            let digits = raw.filter { $0.isASCII && $0.isNumber }
            return digits.count == 5 || digits.count == 9
        default: return true
        }
    }

    static func isCanadian(_ raw: String) -> Bool {
        let chars = Array(compact(raw))
        guard chars.count == 6 else { return false }
        // D, F, I, O, Q and U are never used; W and Z never start a code.
        let letters = Set("ABCEGHJKLMNPRSTVWXYZ")
        for (index, char) in chars.enumerated() {
            if index.isMultiple(of: 2) {
                guard letters.contains(char), !(index == 0 && (char == "W" || char == "Z")) else { return false }
            } else {
                guard char.isASCII, char.isNumber else { return false }
            }
        }
        return true
    }
}

private enum AddressRegions {
    static let provinces = ["AB", "BC", "MB", "NB", "NL", "NS", "NT", "NU", "ON", "PE", "QC", "SK", "YT"]

    /// Same ordering as the shipping estimate: Canada, United States, then alphabetical.
    static let countries: [(code: String, name: String)] = Locale.Region.isoRegions.compactMap { region in
        guard region.identifier.count == 2,
              let name = Locale.current.localizedString(forRegionCode: region.identifier) else { return nil }
        return (region.identifier, name)
    }.sorted {
        let priority = ["CA": 0, "US": 1]
        let left = priority[$0.code] ?? 2
        let right = priority[$1.code] ?? 2
        return left == right ? $0.name.localizedCompare($1.name) == .orderedAscending : left < right
    }
}

// MARK: - Address book

struct AddressBookView: View {
    let book: AddressBook
    @State private var editing: ShippingAddress?
    @State private var pendingDelete: ShippingAddress?

    var body: some View {
        List {
            if book.addresses.isEmpty {
                ContentUnavailableView {
                    Label("No saved addresses", systemImage: "mappin.and.ellipse")
                } description: {
                    Text("Save the places you ship from and to. Your ship-from and ship-to addresses fill in shipping estimates.")
                } actions: {
                    Button("Add Address", systemImage: "plus") { editing = ShippingAddress() }
                        .buttonStyle(.glass)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(book.addresses) { address in
                        Button { editing = address } label: { AddressRow(address: address, book: book) }
                            .buttonStyle(.plain)
                            .listRowBackground(ProfileStyle.card)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = address }
                            }
                            .contextMenu {
                                if address.country == "CA" && book.originID != address.id {
                                    Button("Ship From Here", systemImage: "shippingbox") { book.setOrigin(address) }
                                }
                                if book.destinationID != address.id {
                                    Button("Ship Here", systemImage: "mappin.and.ellipse") { book.setDestination(address) }
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = address }
                            }
                    }
                } footer: {
                    Text("Touch and hold an address to make it your ship-from or ship-to address.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .profileTabBarClearance()
        .background(ProfileStyle.navy)
        .navigationTitle("Addresses")
        .toolbar {
            if !book.addresses.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Address", systemImage: "plus") { editing = ShippingAddress() }
                }
            }
        }
        .sheet(item: $editing) { address in
            AddressEditor(book: book, address: address)
        }
        .alert("Delete \(pendingDelete?.title ?? "address")?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { address in
            Button("Delete Address", role: .destructive) { book.delete(address); pendingDelete = nil }
            Button("Cancel", role: .cancel) {}
        } message: { address in
            Text("\(address.streetLine), \(address.locality) will be removed from this iPhone.")
        }
        .alert("Address error", isPresented: Binding(get: { book.error != nil }, set: { if !$0 { book.error = nil } })) {
            Button("OK") { book.error = nil }
        } message: { Text(book.error ?? "") }
    }
}

private struct AddressRow: View {
    let address: ShippingAddress
    let book: AddressBook

    private var roles: String? {
        let roles = [book.originID == address.id ? "Ship from" : nil, book.destinationID == address.id ? "Ship to" : nil].compactMap { $0 }
        return roles.isEmpty ? nil : roles.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: address.kind.icon)
                .font(.body)
                .foregroundStyle(ProfileStyle.brand)
                .frame(width: 26, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(address.title).font(.headline)
                    Spacer(minLength: 8)
                    if let roles {
                        Text(roles).font(.caption.weight(.semibold)).foregroundStyle(ProfileStyle.brand)
                    }
                }
                if !address.recipient.isEmpty {
                    Text(address.recipient).font(.subheadline)
                }
                Text(address.streetLine).font(.subheadline).foregroundStyle(.secondary)
                Text(address.locality).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edits this address")
    }
}

// MARK: - Address editor

struct AddressEditor: View {
    let book: AddressBook
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ShippingAddress
    @State private var shipFrom: Bool
    @State private var shipTo: Bool
    @State private var confirmDelete = false
    private let isNew: Bool

    init(book: AddressBook, address: ShippingAddress) {
        self.book = book
        isNew = !book.addresses.contains { $0.id == address.id }
        _draft = State(initialValue: address)
        // The first Canadian address becomes the sender automatically, so estimates start filled in.
        _shipFrom = State(initialValue: book.originID == address.id || (book.origin == nil && address.country == "CA" && !book.addresses.contains { $0.id == address.id }))
        _shipTo = State(initialValue: book.destinationID == address.id)
    }

    private func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var postalValid: Bool { PostalCodeFormat.isValid(draft.postalCode, country: draft.country) }
    private var postalRequired: Bool { draft.country == "CA" || draft.country == "US" }
    private var canSave: Bool {
        !trimmed(draft.street).isEmpty && !trimmed(draft.city).isEmpty
            && (postalRequired ? !draft.postalCode.isEmpty && postalValid : true)
    }
    private var showPostalError: Bool {
        !draft.postalCode.isEmpty && !postalValid && PostalCodeFormat.compact(draft.postalCode).count >= (draft.country == "CA" ? 6 : 5)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Label", selection: $draft.kind) {
                        ForEach(ShippingAddress.Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    if draft.kind == .other {
                        TextField("Label, e.g. Cottage", text: $draft.customLabel)
                            .listRowBackground(ProfileStyle.card)
                    }
                }

                Section("Contact") {
                    TextField("Full name (optional)", text: $draft.recipient)
                        .textContentType(.name)
                }
                .listRowBackground(ProfileStyle.card)

                Section {
                    Picker("Country", selection: $draft.country) {
                        ForEach(AddressRegions.countries, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    TextField("Street address", text: $draft.street)
                        .textContentType(.streetAddressLine1)
                    TextField("Apartment, suite or unit (optional)", text: $draft.unit)
                        .textContentType(.streetAddressLine2)
                    TextField("City", text: $draft.city)
                        .textContentType(.addressCity)
                    if draft.country == "CA" {
                        Picker("Province or territory", selection: $draft.region) {
                            Text("Select").tag("")
                            ForEach(AddressRegions.provinces, id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        TextField(draft.country == "US" ? "State" : "State, province or region (optional)", text: $draft.region)
                            .textContentType(.addressState)
                    }
                    TextField(draft.country == "CA" ? "Postal code" : draft.country == "US" ? "ZIP code" : "Postal code (optional)",
                              text: $draft.postalCode)
                        .textContentType(.postalCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(draft.country == "US" ? .numberPad : .default)
                } header: {
                    Text("Address")
                } footer: {
                    if showPostalError {
                        Label(draft.country == "CA" ? "Enter a Canadian postal code, like M5V 2T6." : "Enter a 5-digit ZIP code.",
                              systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                }
                .listRowBackground(ProfileStyle.card)

                Section {
                    Toggle("Ship from this address", isOn: $shipFrom)
                        .disabled(draft.country != "CA")
                    Toggle("Ship to this address", isOn: $shipTo)
                } header: {
                    Text("Shipping estimates")
                } footer: {
                    Text(draft.country == "CA"
                         ? "Postfit uses these to fill in the origin and destination of shipping estimates."
                         : "Shipping estimates ship from Canada, so only Canadian addresses can be your ship-from address.")
                }
                .listRowBackground(ProfileStyle.card)

                if !isNew {
                    Section {
                        Button("Delete Address", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(ProfileStyle.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ProfileStyle.navy)
            .navigationTitle(isNew ? "New Address" : "Edit Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).fontWeight(.semibold).disabled(!canSave)
                }
            }
            .onChange(of: draft.postalCode) { _, value in
                let formatted = PostalCodeFormat.formatted(value, country: draft.country)
                if formatted != value { draft.postalCode = formatted }
            }
            .onChange(of: draft.country) { old, new in
                // Province codes and postal formats don't carry across countries.
                if old == "CA" || new == "CA" { draft.region = "" }
                draft.postalCode = PostalCodeFormat.formatted(draft.postalCode, country: new)
                if new != "CA" { shipFrom = false }
            }
            .alert("Delete this address?", isPresented: $confirmDelete) {
                Button("Delete Address", role: .destructive) {
                    if book.delete(draft) { dismiss() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It will be removed from this iPhone. Shipping estimates keep the postal codes they already use.")
            }
        }
        .tint(ProfileStyle.brand)
        .presentationBackground(ProfileStyle.navy)
        .interactiveDismissDisabled()
    }

    private func save() {
        var clean = draft
        clean.customLabel = String(trimmed(clean.customLabel).prefix(30))
        clean.recipient = trimmed(clean.recipient)
        clean.street = trimmed(clean.street)
        clean.unit = trimmed(clean.unit)
        clean.city = trimmed(clean.city)
        clean.region = trimmed(clean.region)
        clean.postalCode = trimmed(clean.postalCode)
        guard book.save(clean) else { return }
        if shipFrom { book.setOrigin(clean) } else if book.originID == clean.id { book.setOrigin(nil) }
        if shipTo { book.setDestination(clean) } else if book.destinationID == clean.id { book.setDestination(nil) }
        dismiss()
    }
}
