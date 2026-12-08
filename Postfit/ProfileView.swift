import SwiftUI
import PhotosUI
#if os(iOS)
import AVFoundation
#endif

/// Account styling that mirrors the app's existing navy canvas, cyan accents and 8% white cards.
enum ProfileStyle {
    static let navy = PackagingAppearance.background
    static let brand = Color(red: 70 / 255, green: 203 / 255, blue: 1)
    static let card = Color.white.opacity(0.08)
    static let pressed = Color.white.opacity(0.06)
    static let radius: CGFloat = 18
    static let pagePadding: CGFloat = 24
}

extension View {
    /// Pushed Account pages don't inherit the floating tab bar's inset, so reserve room for it
    /// (the same 88 pt clearance the Packaging screens use).
    func profileTabBarClearance() -> some View {
        contentMargins(.bottom, 88, for: .scrollContent)
    }
}

/// Locally stored profile photo, kept beside saved measurements in Application Support.
@MainActor @Observable final class ProfilePhotoStore {
    private(set) var data: Data?
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Postfit/profile-photo.jpg")) {
        self.url = url
        data = try? Data(contentsOf: url)
    }

    func save(_ newData: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try newData.write(to: url, options: .atomic)
        data = newData
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        data = nil
    }

    /// Avatars are displayed small, so keep a compact JPEG instead of a full-resolution photo.
    /// Returns nil when the data isn't a readable image.
    nonisolated static func prepared(_ data: Data) -> Data? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        let side: CGFloat = 512
        let scale = min(1, side / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.85)
        #else
        return nil
        #endif
    }
}

private enum ProfileRoute: Hashable {
    case addresses, help, privacy, about
}

private struct ProfileEditRequest: Identifiable {
    let id = UUID()
    var pickedPhoto: PhotosPickerItem?
}

struct ProfileView: View {
    let saved: SavedMeasurements

    @AppStorage(ProfileDataKeys.name) private var name = ""
    @AppStorage(ShippingDefaultsKeys.originPostal) private var originPostal = ""
    @AppStorage(ShippingDefaultsKeys.destinationCountry) private var destinationCountry = "CA"
    @AppStorage(ShippingDefaultsKeys.destinationPostal) private var destinationPostal = ""
    @AppStorage(ProfileDataKeys.preferredCarrier) private var preferredCarrier = ShippingCarrier.canadaPost
    @AppStorage("scanner.improvedSupport") private var improvedSupport = false
    @State private var photo = ProfilePhotoStore()
    @State private var addresses = AddressBook()
    @State private var path: [ProfileRoute] = []
    @State private var editRequest: ProfileEditRequest?
    @State private var newAddress: ShippingAddress?
    @State private var choosingPhoto = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var editingPadding = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    header
                    shippingSection
                    preferencesSection
                    supportSection
                    appSection
                }
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, ProfileStyle.pagePadding)
                .padding(.top, 8)
            }
            .scrollIndicators(.hidden)
            .profileTabBarClearance()
            .onChange(of: editingPadding) { _, editing in
                // The Account page ignores the keyboard (so the tab bar stays put); lift the control above it instead.
                guard editing else { return }
                withAnimation(.snappy) { scroller.scrollTo("defaultPadding", anchor: UnitPoint(x: 0.5, y: 0.2)) }
            }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(ProfileStyle.navy)
            .navigationTitle("Account")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editRequest = ProfileEditRequest() }
                        .accessibilityLabel("Edit profile")
                }
            }
            .navigationDestination(for: ProfileRoute.self) { route in
                switch route {
                case .addresses: AddressBookView(book: addresses)
                case .help: HelpCenterView()
                case .privacy: PrivacyDataView(saved: saved, addresses: addresses, photo: photo)
                case .about: AboutPostfitView()
                }
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            editRequest = ProfileEditRequest(pickedPhoto: item)
        }
        .sheet(item: $editRequest) { request in
            EditProfileSheet(name: $name, photo: photo, request: request)
        }
        .sheet(item: $newAddress) { address in
            AddressEditor(book: addresses, address: address)
        }
    }

    // MARK: Header

    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        return layout {
            Button { choosingPhoto = true } label: {
                ProfileAvatar(photo: photo.data, name: trimmedName, size: 80)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .offset(x: 2, y: 2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(photo.data == nil ? "Add profile photo" : "Change profile photo")

            VStack(alignment: .leading, spacing: 4) {
                Text(trimmedName.isEmpty ? "Add your name" : trimmedName)
                    .font(.title2.bold())
                    .foregroundStyle(trimmedName.isEmpty ? .secondary : .primary)
                    .lineLimit(2)
                if let origin = addresses.origin, !origin.city.isEmpty {
                    Label("Ships from \(origin.city)\(origin.region.isEmpty ? "" : ", \(origin.region)")", systemImage: "location.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text("Local profile · stored on this iPhone")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Shipping

    private var canadianAddresses: [ShippingAddress] { addresses.addresses.filter { $0.country == "CA" } }

    private var shippingSection: some View {
        ProfileSection("Shipping", footer: "Your ship-from and ship-to addresses fill in shipping estimates.") {
            VStack(spacing: 0) {
                Menu {
                    if !canadianAddresses.isEmpty {
                        Picker("Ship from", selection: Binding(
                            get: { addresses.originID },
                            set: { id in addresses.setOrigin(addresses.addresses.first { $0.id == id }) })) {
                            ForEach(canadianAddresses) { Label($0.title, systemImage: $0.kind.icon).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.inline)
                    }
                    addressMenuActions
                } label: {
                    RouteStop(role: "Ship from", isOrigin: true, content: originSummary)
                }
                .accessibilityHint("Choose the address you ship from")

                Menu {
                    if !addresses.addresses.isEmpty {
                        Picker("Ship to", selection: Binding(
                            get: { addresses.destinationID },
                            set: { id in addresses.setDestination(addresses.addresses.first { $0.id == id }) })) {
                            ForEach(addresses.addresses) { Label($0.title, systemImage: $0.kind.icon).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.inline)
                    }
                    addressMenuActions
                } label: {
                    RouteStop(role: "Ship to", isOrigin: false, content: destinationSummary)
                }
                .accessibilityHint("Choose the address you usually ship to")

                ProfileDivider()

                NavigationLink(value: ProfileRoute.addresses) {
                    ProfileRow(title: "Address book", icon: "book.closed",
                               value: addresses.addresses.isEmpty ? "Add" : "\(addresses.addresses.count.formatted()) saved",
                               trailing: "chevron.right")
                }
                .buttonStyle(ProfileCardButtonStyle())
            }
        }
    }

    @ViewBuilder
    private var addressMenuActions: some View {
        Button("Add Address", systemImage: "plus") { newAddress = ShippingAddress() }
        if !addresses.addresses.isEmpty {
            Button("Manage Addresses", systemImage: "book.closed") { path.append(.addresses) }
        }
    }

    private var originSummary: RouteStop.Content {
        if let origin = addresses.origin {
            return .init(title: origin.title, lines: [origin.streetLine, origin.locality])
        }
        if !originPostal.isEmpty {
            return .init(title: originPostal, lines: ["Postal code from your shipping estimates"])
        }
        return .init(title: "Add your ship-from address", lines: [], isPrompt: true)
    }

    private var destinationSummary: RouteStop.Content {
        if let destination = addresses.destination {
            return .init(title: destination.title, lines: [destination.streetLine, destination.locality])
        }
        let country = Locale.current.localizedString(forRegionCode: destinationCountry) ?? destinationCountry
        return .init(title: destinationPostal.isEmpty ? country : "\(country) · \(destinationPostal)",
                     lines: ["From your shipping estimates"])
    }

    // MARK: Preferences

    private var preferencesSection: some View {
        ProfileSection("Shipping preferences") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Preferred carrier").font(.subheadline.weight(.semibold))
                    Text("Opens first in manual shipping estimates and AR previews of saved items.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let tiles = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10))
                    : AnyLayout(HStackLayout(spacing: 10))
                tiles {
                    ForEach(ShippingCarrier.browsingOrder) { carrier in
                        CarrierTile(carrier: carrier, selected: preferredCarrier == carrier) { preferredCarrier = carrier }
                    }
                }
            }
            .padding(16)

            ProfileDivider()

            DefaultPaddingRow(editing: $editingPadding)
                .id("defaultPadding")
        }
    }

    // MARK: Support

    private var supportSection: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 10) {
            ProfileSectionTitle("Help & privacy")
            layout {
                NavigationLink(value: ProfileRoute.help) {
                    SupportTile(icon: "questionmark.circle.fill", title: "Help & Guides",
                                detail: "Measuring, packaging and estimates")
                }
                NavigationLink(value: ProfileRoute.privacy) {
                    SupportTile(icon: "hand.raised.fill", title: "Privacy & Data",
                                detail: "What's stored, export and erase")
                }
            }
            .buttonStyle(ProfileTileButtonStyle())
        }
    }

    // MARK: App

    private var appSection: some View {
        ProfileSection("App") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Improved scanning", isOn: $improvedSupport)
                Text("Tries a denser nearby surface search when normal detection cannot find support. Turn off to use the original scanner. Start a new scan after changing this.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            ProfileDivider()
            #if os(iOS)
            CameraAccessRow()
            ProfileDivider()
            #endif
            NavigationLink(value: ProfileRoute.about) {
                ProfileRow(title: "About Postfit", icon: "info.circle", value: Self.appVersion, trailing: "chevron.right")
            }
            .buttonStyle(ProfileCardButtonStyle())
        }
    }

    private static let appVersion: String = {
        let info = Bundle.main.infoDictionary
        return "Version \(info?["CFBundleShortVersionString"] as? String ?? "–")"
    }()
}

// MARK: - Building blocks

private struct ProfileSectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.headline)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ProfileSection<Content: View>: View {
    let title: String
    let footer: String?
    @ViewBuilder let content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProfileSectionTitle(title)
            VStack(spacing: 0) { content }
                .background(ProfileStyle.card, in: RoundedRectangle(cornerRadius: ProfileStyle.radius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: ProfileStyle.radius, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ProfileRow: View {
    let title: String
    let icon: String
    let value: String
    var valueIsPrompt = false
    /// SF Symbol shown only on interactive rows, so static rows never look tappable.
    var trailing: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .foregroundStyle(ProfileStyle.brand)
                .frame(width: 26)
                .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundStyle(valueIsPrompt ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.trailing)
            if let trailing {
                Image(systemName: trailing)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// One end of the ship-from → ship-to route, joined to the other by a dashed rail.
private struct RouteStop: View {
    struct Content {
        var title: String
        var lines: [String]
        var isPrompt = false
    }

    let role: String
    let isOrigin: Bool
    let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 4) {
                if !isOrigin { rail.frame(height: 14) }
                Circle()
                    .fill(isOrigin ? ProfileStyle.brand : .clear)
                    .strokeBorder(ProfileStyle.brand, lineWidth: 2)
                    .frame(width: 12, height: 12)
                    .padding(.top, isOrigin ? 20 : 0)
                if isOrigin { rail.frame(maxHeight: .infinity) } else { Spacer(minLength: 0) }
            }
            .frame(width: 26)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(role.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(content.title)
                    .font(.headline)
                    .foregroundStyle(content.isPrompt ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                ForEach(content.lines, id: \.self) { line in
                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.top, isOrigin ? 16 : 10)
            .padding(.bottom, isOrigin ? 10 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, isOrigin ? 30 : 24)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var rail: some View {
        Rectangle()
            .fill(ProfileStyle.brand.opacity(0.4))
            .frame(width: 2)
    }
}

private struct CarrierTile: View {
    let carrier: ShippingCarrier
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(carrier.logoAsset)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .accessibilityHidden(true)
                Text(carrier.rawValue)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(selected ? 0.12 : 0.04),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? ProfileStyle.brand : .clear, lineWidth: 2)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(ProfileStyle.brand)
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(carrier.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// Default padding, typed or stepped in cm or inches. Always stored in centimetres,
/// which is what the Manual measurement screen reads.
private struct DefaultPaddingRow: View {
    enum Unit: String, CaseIterable, Identifiable {
        case cm, inches = "in"
        var id: String { rawValue }
        var centimetres: Double { self == .cm ? 1 : 2.54 }
        var step: Double { self == .cm ? 0.5 : 0.25 }
        var spoken: String { self == .cm ? "centimetres" : "inches" }
    }

    /// Matches the padding range the Manual measurement screen accepts.
    static let maxCentimetres = 100.0

    @AppStorage(ProfileDataKeys.defaultPadding) private var paddingCm = 0.5
    @AppStorage(ProfileDataKeys.paddingUnit) private var unit = Unit.cm
    @State private var text = ""
    @Binding var editing: Bool
    @ScaledMetric(relativeTo: .body) private var controlHeight = 56.0

    private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    private var maximum: Double { (Self.maxCentimetres / unit.centimetres * 100).rounded(.down) / 100 }
    /// The displayed value is always derived from the stored centimetres, so switching units never drifts.
    private var value: Double { Self.rounded(paddingCm / unit.centimetres) }
    private var typed: Double? { Double(text) }
    private var overMaximum: Bool { (typed ?? 0) > maximum }

    private func format(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    /// Clamps to 0…max in the current unit and stores centimetres to two decimal places.
    private func store(_ number: Double) {
        paddingCm = Self.rounded(min(max(number, 0), maximum) * unit.centimetres)
    }

    private func adjust(by steps: Double) {
        let base = min(typed ?? value, maximum)
        store(Self.rounded(base + steps * unit.step))
        text = format(value)
    }

    /// Digits plus one decimal point, at most three whole digits and two decimal places.
    /// Extra characters are rejected as they're typed or pasted, never trimmed afterwards.
    static func sanitized(_ input: String) -> String {
        var result = ""
        var hasPoint = false
        var whole = 0
        var decimals = 0
        for char in input {
            if char.isASCII && char.isNumber {
                if hasPoint {
                    guard decimals < 2 else { continue }
                    decimals += 1
                } else {
                    guard whole < 3 else { continue }
                    whole += 1
                }
                result.append(char)
            } else if (char == "." || char == ","), !hasPoint {
                hasPoint = true
                result.append(".")
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "square.stack.3d.up")
                    .foregroundStyle(ProfileStyle.brand)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Default Padding")
                    Text("Added to every side of your item.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("Unit", selection: $unit) {
                    ForEach(Unit.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityLabel("Padding unit")
            }

            HStack(spacing: 0) {
                stepButton("minus", label: "Decrease padding", steps: -1, enabled: (typed ?? value) > 0)
                Divider().frame(height: controlHeight * 0.5).overlay(Color.white.opacity(0.1))
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    PaddingNumberField(text: $text, isEditing: $editing,
                                       accessibilityLabel: "Default padding in \(unit.spoken) per side")
                        .fixedSize()
                    Text(unit.rawValue)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { editing = true }
                Divider().frame(height: controlHeight * 0.5).overlay(Color.white.opacity(0.1))
                stepButton("plus", label: "Increase padding", steps: 1, enabled: (typed ?? value) < maximum)
            }
            .frame(height: controlHeight)
            .sensoryFeedback(.selection, trigger: paddingCm) { _, _ in !editing }
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(overMaximum ? Color.orange : editing ? ProfileStyle.brand : .clear, lineWidth: 1.5)
            }

            HStack(alignment: .center, spacing: 12) {
                Group {
                    if overMaximum {
                        Label("The maximum is \(format(maximum)) \(unit.rawValue) per side.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    } else if unit == .inches {
                        Text("Used for manual measurements as \(format(paddingCm)) cm per side.")
                    } else {
                        Text("Used for manual measurements. 0 to \(format(maximum)) cm.")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .onAppear { text = format(value) }
        .onChange(of: text) { _, newValue in
            let clean = Self.sanitized(newValue)
            if clean != newValue { text = clean; return }
            // Save while typing when the number is in range; anything over the limit waits until editing ends.
            if let typed, typed <= maximum { store(typed) }
        }
        .onChange(of: editing) { _, isEditing in
            // Ending an edit (including the keyboard checkmark) commits, clamps and reformats the value.
            guard !isEditing else { return }
            if let typed { store(typed) }
            text = format(value)
        }
        .onChange(of: unit) { _, _ in text = format(value) }
        .onChange(of: paddingCm) { _, _ in
            if !editing { text = format(value) }
        }
    }

    private func stepButton(_ icon: String, label: String, steps: Double, enabled: Bool) -> some View {
        Button { adjust(by: steps) } label: {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(enabled ? AnyShapeStyle(ProfileStyle.brand) : AnyShapeStyle(.tertiary))
                .frame(width: controlHeight, height: controlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue("\(format(value)) \(unit.spoken)")
    }
}

/// The Default Padding number field. UIKit so it can show a floating done capsule above the
/// decimal pad, which has no return key of its own.
private struct PaddingNumberField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isEditing: Bool
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = .decimalPad
        field.textAlignment = .center
        field.textColor = .white
        field.tintColor = UIColor(ProfileStyle.brand)
        field.font = UIFontMetrics(forTextStyle: .title2)
            .scaledFont(for: .monospacedDigitSystemFont(ofSize: 22, weight: .semibold))
        field.adjustsFontForContentSizeCategory = true
        field.attributedPlaceholder = NSAttributedString(string: "0", attributes: [.foregroundColor: UIColor.tertiaryLabel])
        field.text = text
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.required, for: .horizontal)

        context.coordinator.field = field
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        field.accessibilityLabel = accessibilityLabel
        // Only apply changes that came from SwiftUI (steppers, unit switch, commit), never echo the person's typing back.
        if field.text != text && text != context.coordinator.lastTyped {
            field.text = text
            field.invalidateIntrinsicContentSize()
        }
        // Only act when SwiftUI itself changes the editing state (e.g. tapping beside the number).
        // Changes that start in UIKit already updated `lastEditing`, so they never echo back here.
        guard isEditing != context.coordinator.lastEditing else { return }
        context.coordinator.lastEditing = isEditing
        if isEditing, !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !isEditing, field.isFirstResponder {
            field.resignFirstResponder()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: UITextField, context: Context) -> CGSize? {
        let content = (field.text?.isEmpty ?? true) ? "0" : field.text ?? "0"
        let width = (content as NSString).size(withAttributes: [.font: field.font as Any]).width
        return CGSize(width: ceil(width) + 6, height: field.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: PaddingNumberField
        weak var field: UITextField?
        /// The last value typed in UIKit, so SwiftUI updates don't overwrite active input.
        var lastTyped: String?
        /// The editing state last applied, from either side.
        var lastEditing = false

        init(_ parent: PaddingNumberField) { self.parent = parent }

        /// Rejects anything that isn't a valid number with at most two decimals, whether typed or pasted.
        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let current = textField.text ?? ""
            guard let swiftRange = Range(range, in: current) else { return false }
            let proposed = current.replacingCharacters(in: swiftRange, with: string)
            let clean = DefaultPaddingRow.sanitized(proposed)
            guard clean != proposed else { return true }
            textField.text = clean
            textChanged(textField)
            return false
        }

        @objc func textChanged(_ textField: UITextField) {
            let value = textField.text ?? ""
            lastTyped = value
            textField.invalidateIntrinsicContentSize()
            parent.text = value
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            lastEditing = true
            showDoneCapsule(in: textField.window)
            if !parent.isEditing { parent.isEditing = true }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            lastEditing = false
            lastTyped = nil
            hideDoneCapsule()
            if parent.isEditing { parent.isEditing = false }
        }

        // MARK: Floating done capsule

        /// Not an `inputAccessoryView`: iOS draws the keyboard backdrop behind accessory views.
        /// Instead, a Liquid Glass capsule sits in the window, pinned just above the keyboard
        /// with the keyboard layout guide, so it rides up and down with the keyboard itself.
        private var capsule: UIView?

        private func showDoneCapsule(in window: UIWindow?) {
            // The keyboard layout guide tracks the keyboard on view-controller views, not on the window.
            guard capsule == nil, let host = window?.rootViewController?.view else { return }
            let glass = UIVisualEffectView(effect: nil)
            glass.cornerConfiguration = .capsule()
            glass.translatesAutoresizingMaskIntoConstraints = false

            var configuration = UIButton.Configuration.plain()
            // Matches the system keyboard accessory's checkmark: ~19 pt wide, regular stroke, plain white.
            configuration.image = UIImage(systemName: "checkmark",
                                          withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .regular))
            configuration.baseForegroundColor = .white
            configuration.contentInsets = .zero
            let done = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.done() })
            done.accessibilityLabel = "Done"
            done.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView.addSubview(done)
            host.addSubview(glass)

            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
                glass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
                glass.heightAnchor.constraint(equalToConstant: 48),
                glass.bottomAnchor.constraint(equalTo: host.keyboardLayoutGuide.topAnchor, constant: -12),
                done.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -6),
                done.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
                done.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                done.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            ])
            // Glass materialises by animating its effect (never its alpha), as the keyboard slides up.
            UIView.animate(withDuration: 0.25) { glass.effect = UIGlassEffect(style: .regular) }
            capsule = glass
        }

        private func hideDoneCapsule() {
            guard let glass = capsule as? UIVisualEffectView else { return }
            capsule = nil
            glass.contentView.subviews.forEach { $0.isHidden = true }
            // Dematerialises as the keyboard slides down, then is removed so nothing lingers.
            UIView.animate(withDuration: 0.2, animations: { glass.effect = nil }) { _ in glass.removeFromSuperview() }
        }

        /// The capsule's checkmark: ending editing commits the value through the row's existing logic.
        @objc func done() {
            field?.resignFirstResponder()
        }
    }
}

private struct SupportTile: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(ProfileStyle.brand)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Text(title).font(.headline)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

private struct ProfileDivider: View {
    var body: some View {
        Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 56)
    }
}

private struct ProfileCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? ProfileStyle.pressed : .clear)
    }
}

private struct ProfileTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.white.opacity(0.12) : ProfileStyle.card,
                        in: RoundedRectangle(cornerRadius: ProfileStyle.radius, style: .continuous))
    }
}

#if os(iOS)
/// Shows the real camera permission and either asks for it or opens this app's page in Settings.
private struct CameraAccessRow: View {
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var value: String {
        switch status {
        case .authorized: "Allowed"
        case .denied: "Off"
        case .restricted: "Restricted"
        default: "Allow"
        }
    }

    var body: some View {
        Button {
            if status == .notDetermined {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    status = AVCaptureDevice.authorizationStatus(for: .video)
                }
            } else if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            ProfileRow(title: "Camera access", icon: "camera", value: value,
                       valueIsPrompt: status == .notDetermined,
                       trailing: status == .notDetermined ? "chevron.right" : "arrow.up.forward")
        }
        .buttonStyle(ProfileCardButtonStyle())
        .accessibilityHint(status == .notDetermined ? "Asks for camera access" : "Opens Postfit in the Settings app")
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { status = AVCaptureDevice.authorizationStatus(for: .video) }
        }
    }
}
#endif

// MARK: - Avatar

private struct ProfileAvatar: View {
    let photo: Data?
    let name: String
    let size: CGFloat

    private var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        ZStack {
            #if canImport(UIKit)
            if let photo, let image = UIImage(data: photo) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder
            }
            #else
            placeholder
            #endif
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            Circle().fill(ProfileStyle.brand.opacity(0.16))
            if initials.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.4))
            } else {
                Text(initials)
                    .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(ProfileStyle.brand)
    }
}

// MARK: - Edit sheet

private struct EditProfileSheet: View {
    private enum PhotoDraft: Equatable {
        case unchanged
        case replaced(Data)
        case removed
    }

    @Binding var name: String
    let photo: ProfilePhotoStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draftName: String
    @State private var photoDraft = PhotoDraft.unchanged
    @State private var pickerItem: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var photoError: String?
    @State private var saveError: String?
    @State private var confirmRemove = false

    private static let nameLimit = 40

    init(name: Binding<String>, photo: ProfilePhotoStore, request: ProfileEditRequest) {
        _name = name
        self.photo = photo
        _draftName = State(initialValue: name.wrappedValue)
        _pickerItem = State(initialValue: request.pickedPhoto)
    }

    private var previewPhoto: Data? {
        switch photoDraft {
        case .unchanged: photo.data
        case .replaced(let data): data
        case .removed: nil
        }
    }
    private var cleanName: String {
        String(draftName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
    }
    private var hasChanges: Bool { cleanName != name || photoDraft != .unchanged }

    var body: some View {
        NavigationStack {
            Form {
                photoSection
                Section {
                    TextField("Your name", text: $draftName)
                        .textContentType(.name)
                        .submitLabel(.done)
                        .listRowBackground(ProfileStyle.card)
                } header: {
                    Text("Display name")
                } footer: {
                    Text("Shown on your Account page on this iPhone. Up to \(Self.nameLimit) characters.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(ProfileStyle.navy)
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(loadingPhoto)
                }
            }
            .onChange(of: draftName) { _, value in
                if value.count > Self.nameLimit { draftName = String(value.prefix(Self.nameLimit)) }
            }
            .task(id: pickerItem) {
                guard let item = pickerItem else { return }
                await loadPhoto(item)
                pickerItem = nil
            }
            .alert("Couldn't save profile", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
        .tint(ProfileStyle.brand)
        .presentationBackground(ProfileStyle.navy)
        .interactiveDismissDisabled(hasChanges)
    }

    private var photoSection: some View {
        Section {
            VStack(spacing: 16) {
                ProfileAvatar(photo: previewPhoto, name: cleanName, size: 104)
                    .overlay {
                        if loadingPhoto {
                            Circle().fill(.black.opacity(0.45))
                            ProgressView().tint(.white)
                        }
                    }
                    .animation(reduceMotion ? nil : .default, value: previewPhoto)

                HStack(spacing: 12) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(previewPhoto == nil ? "Choose Photo" : "Change Photo", systemImage: "photo")
                    }
                    if previewPhoto != nil {
                        Button("Remove", systemImage: "trash", role: .destructive) { confirmRemove = true }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glass)
                .disabled(loadingPhoto)

                if let photoError {
                    Text(photoError)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
            .alert("Remove profile photo?", isPresented: $confirmRemove) {
                Button("Remove Photo", role: .destructive) { photoDraft = .removed }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your photo is removed when you tap Save.")
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        loadingPhoto = true
        photoError = nil
        defer { loadingPhoto = false }
        do {
            guard let raw = try await item.loadTransferable(type: Data.self) else {
                photoError = "That photo isn't available. Try another one."
                return
            }
            // Downscale off the main thread; the result stays a draft until Save.
            guard let prepared = await Task.detached(operation: { ProfilePhotoStore.prepared(raw) }).value else {
                photoError = "That photo couldn't be read. Try another one."
                return
            }
            photoDraft = .replaced(prepared)
        } catch {
            photoError = "That photo couldn't be loaded. Try another one."
        }
    }

    private func save() {
        do {
            switch photoDraft {
            case .replaced(let data): try photo.save(data)
            case .removed: try photo.remove()
            case .unchanged: break
            }
        } catch {
            saveError = "Your photo couldn't be saved. Check your iPhone's available storage and try again."
            return
        }
        name = cleanName
        dismiss()
    }
}

#Preview {
    ProfileView(saved: SavedMeasurements())
        .foregroundStyle(.white)
        .tint(Color(red: 0, green: 0.77, blue: 0.94))
        .preferredColorScheme(.dark)
}
