import SwiftUI
import UniformTypeIdentifiers

/// Every UserDefaults key Postfit uses for personal details and preferences.
enum ProfileDataKeys {
    static let name = "profile.name"
    static let preferredCarrier = "shipping.preferredCarrier"
    static let defaultPadding = "measure.defaultPadding"
    static let paddingUnit = "measure.paddingUnit"
    static let all = [name, preferredCarrier, defaultPadding, paddingUnit,
                      ShippingDefaultsKeys.originPostal, ShippingDefaultsKeys.destinationCountry,
                      ShippingDefaultsKeys.destinationPostal, ShippingDefaultsKeys.originAddressID,
                      ShippingDefaultsKeys.destinationAddressID]
}

/// A readable JSON copy of everything Postfit keeps about the person, built when it's shared.
struct PostfitDataExport: Transferable {
    struct Payload: Encodable {
        struct Profile: Encodable { let name: String; let hasPhoto: Bool }
        struct Shipping: Encodable {
            let originPostalCode: String
            let destinationCountry: String
            let destinationPostalCode: String
            let preferredCarrier: String
            let defaultPaddingCm: Double
        }
        struct Measurement: Encodable {
            let name: String; let lengthCm: Double; let widthCm: Double; let heightCm: Double
            let paddingCm: Double; let saved: Date
        }
        let exported: Date
        let profile: Profile
        let shipping: Shipping
        let addresses: [ShippingAddress]
        let savedMeasurements: [Measurement]
    }

    let payload: Payload

    @MainActor init(saved: SavedMeasurements, addresses: AddressBook, hasPhoto: Bool) {
        let defaults = UserDefaults.standard
        payload = Payload(
            exported: .now,
            profile: .init(name: defaults.string(forKey: ProfileDataKeys.name) ?? "", hasPhoto: hasPhoto),
            shipping: .init(
                originPostalCode: defaults.string(forKey: ShippingDefaultsKeys.originPostal) ?? "",
                destinationCountry: defaults.string(forKey: ShippingDefaultsKeys.destinationCountry) ?? "CA",
                destinationPostalCode: defaults.string(forKey: ShippingDefaultsKeys.destinationPostal) ?? "",
                preferredCarrier: defaults.string(forKey: ProfileDataKeys.preferredCarrier) ?? ShippingCarrier.canadaPost.rawValue,
                defaultPaddingCm: defaults.object(forKey: ProfileDataKeys.defaultPadding) as? Double ?? 0.5),
            addresses: addresses.addresses,
            savedMeasurements: saved.items.map {
                .init(name: $0.name, lengthCm: $0.dimensions.length, widthCm: $0.dimensions.width,
                      heightCm: $0.dimensions.height, paddingCm: $0.padding, saved: $0.date)
            })
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { export in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(export.payload)
        }
        .suggestedFileName("Postfit Data.json")
    }
}

// MARK: - Privacy & data

struct PrivacyDataView: View {
    let saved: SavedMeasurements
    let addresses: AddressBook
    let photo: ProfilePhotoStore

    @State private var confirmErase = false
    @State private var eraseResult: String?
    @State private var eraseFailed = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "lock.iphone")
                        .font(.title)
                        .foregroundStyle(ProfileStyle.brand)
                    Text("Your information stays with Postfit on this iPhone")
                        .font(.title3.bold())
                    Text("Postfit has no accounts and doesn't upload or sync your profile, addresses or measurements. Like other app data, they can be included in your iPhone's backups, depending on your iOS settings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }

            Section("What Postfit stores") {
                storedRow("Profile", icon: "person.crop.circle", detail: "Your display name and profile photo.")
                storedRow("Addresses", icon: "book.closed", detail: "\(addresses.addresses.count.formatted()) saved, plus your ship-from and ship-to choices.")
                storedRow("Shipping details", icon: "globe", detail: "Postal codes and destination country used in estimates.")
                storedRow("Preferences", icon: "slider.horizontal.3", detail: "Preferred carrier and default padding.")
                storedRow("Saved measurements", icon: "bookmark", detail: "\(saved.items.count.formatted()) items with their sizes and padding.")
            }
            .listRowBackground(ProfileStyle.card)

            Section {
                storedRow("Camera", icon: "camera", detail: "Used live for measuring and AR previews. Postfit doesn't save camera images.")
                storedRow("Internet", icon: "network", detail: "Postfit downloads its packaging catalog. That request doesn't include your personal information. Carrier links open in your browser.")
            } header: {
                Text("What Postfit doesn't keep")
            }
            .listRowBackground(ProfileStyle.card)

            Section {
                ShareLink(item: PostfitDataExport(saved: saved, addresses: addresses, hasPhoto: photo.data != nil),
                          preview: SharePreview("Postfit Data", image: Image(systemName: "doc.text"))) {
                    Label("Export My Data", systemImage: "square.and.arrow.up")
                }
            } footer: {
                Text("Creates a JSON file with your profile, addresses, shipping details, preferences and saved measurements. Your photo isn't included.")
            }
            .listRowBackground(ProfileStyle.card)

            Section {
                Button(role: .destructive) { confirmErase = true } label: {
                    Label("Erase All Postfit Data", systemImage: "trash")
                }
            } footer: {
                Text("Removes everything listed above from this iPhone. This can't be undone.")
            }
            .listRowBackground(ProfileStyle.card)
        }
        .scrollContentBackground(.hidden)
        .profileTabBarClearance()
        .background(ProfileStyle.navy)
        .navigationTitle("Privacy & Data")
        .alert("Erase all Postfit data?", isPresented: $confirmErase) {
            Button("Erase All Data", role: .destructive, action: erase)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your name, photo, \(addresses.addresses.count.formatted()) addresses, \(saved.items.count.formatted()) saved measurements, shipping details and preferences will be permanently removed from this iPhone.")
        }
        .alert(eraseFailed ? "Some data couldn't be erased" : "Postfit data erased",
               isPresented: Binding(get: { eraseResult != nil }, set: { if !$0 { eraseResult = nil } })) {
            Button("OK") { eraseResult = nil }
        } message: {
            Text(eraseResult ?? "")
        }
    }

    private func storedRow(_ title: String, icon: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .foregroundStyle(ProfileStyle.brand)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func erase() {
        var failures: [String] = []
        for item in saved.items { saved.delete(item) }
        if !saved.items.isEmpty { failures.append("saved measurements") }
        do { try photo.remove() } catch { failures.append("profile photo") }
        do { try addresses.removeAll() } catch { failures.append("addresses") }
        ProfileDataKeys.all.forEach { UserDefaults.standard.removeObject(forKey: $0) }

        eraseFailed = !failures.isEmpty
        eraseResult = failures.isEmpty
            ? "Your profile, addresses, saved measurements, shipping details and preferences have been removed."
            : "Postfit couldn't remove your \(failures.formatted(.list(type: .and))). Please try again."
    }
}

// MARK: - About

struct AboutPostfitView: View {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }
    private var version: String { info["CFBundleShortVersionString"] as? String ?? "–" }
    private var build: String { info["CFBundleVersion"] as? String ?? "–" }

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    // Matches the bracketed wordmark on the welcome screen.
                    HStack(spacing: 2) {
                        Text("[").foregroundStyle(.cyan)
                        Text("Postfit")
                        Text("]").foregroundStyle(.cyan)
                    }
                    .font(.largeTitle.bold())
                    Text("Find the Perfect Fit")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }

            Section("App") {
                LabeledContent("Version", value: version)
                LabeledContent("Build", value: build)
            }
            .listRowBackground(ProfileStyle.card)

            Section {
                Text("Postfit measures items, compares them with published carrier packaging and size limits, estimates postage and previews packages in AR.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } header: {
                Text("About")
            } footer: {
                Text("Packaging sizes, limits and rates come from published Canada Post, UPS and Purolator information. Always confirm with the carrier before you ship.")
            }
            .listRowBackground(ProfileStyle.card)
        }
        .scrollContentBackground(.hidden)
        .profileTabBarClearance()
        .background(ProfileStyle.navy)
        .navigationTitle("About Postfit")
        .navigationBarTitleDisplayMode(.inline)
    }
}
