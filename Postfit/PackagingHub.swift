import SwiftUI

/// One packaging option checked against the current item.
struct FitCandidate: Identifiable {
    enum Source {
        case carrier(PackageOption, ShippingCarrier)
        case box(SavedBox)
    }

    let id: String
    let name: String
    let space: Dimensions
    let source: Source
    let fit: BoxFit

    var tint: Color {
        if case .carrier(_, let carrier) = source { return carrier.color }
        return PackagingAppearance.brand
    }
    var fits: Bool { if case .fits = fit { return true } else { return false } }

    /// Every rigid option with listed dimensions, plus the person's own boxes (by inside size).
    /// Fitting options come first, smallest box first.
    static func all(packages: [PackageOption], boxes: [SavedBox], object: Dimensions?, padding: Double) -> [FitCandidate] {
        var result: [FitCandidate] = boxes.map {
            FitCandidate(id: "box-\($0.id)", name: $0.name, space: $0.inside, source: .box($0),
                         fit: BoxFit(object: object, space: $0.inside, padding: padding))
        }
        for carrier in ShippingCarrier.browsingOrder {
            for package in CarrierPackaging.supplies(for: carrier, catalog: packages).compactMap(\.package) {
                var name = package.name
                if name.hasPrefix(carrier.rawValue + " ") { name.removeFirst(carrier.rawValue.count + 1) }
                result.append(FitCandidate(id: package.id, name: name, space: package.dimensions,
                                           source: .carrier(package, carrier),
                                           fit: BoxFit(object: object, space: package.dimensions, padding: padding)))
            }
        }
        return result.sorted { lhs, rhs in
            lhs.fits != rhs.fits ? lhs.fits : lhs.space.volume < rhs.space.volume
        }
    }
}

struct CarrierPackagingView: View {
    let packages: [PackageOption]
    let object: Dimensions?
    let padding: Double
    let shipments: ShipmentStore
    /// Opens the existing Measure workflow; `true` switches it to "My packed box".
    var measure: (_ packedBox: Bool) -> Void = { _ in }
    let preview: (PackageOption) -> Void

    @State private var boxes = BoxStore()
    @State private var editingBox: SavedBox?
    @State private var editingShipment: TrackedShipment?
    @State private var toast: String?
    @State private var pendingDelete: TrackedShipment?
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    private var candidates: [FitCandidate] {
        FitCandidate.all(packages: packages, boxes: boxes.boxes, object: object, padding: padding)
    }
    private var track: TrackAction { TrackAction(openURL: openURL, toast: $toast) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    FitCheckCard(object: object, padding: padding, candidates: candidates,
                                 packages: packages, boxes: boxes, measure: measure, preview: preview)
                    quickActions
                    carriersSection
                    shipmentsSection
                    boxesSection
                    guideSection
                }
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(20)
                .padding(.bottom, 88)
            }
            .background(HubBackground())
            .navigationTitle("Packaging")
            .navigationSubtitle("Find a fit, pack it and track it")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ShippingEstimateButton() } }
            .swipeActionsContainer()
            .toast($toast)
            .alert("Delete this tracking number?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                presenting: pendingDelete) { shipment in
                Button("Delete", role: .destructive) { shipments.delete(shipment); pendingDelete = nil }
                Button("Cancel", role: .cancel) {}
            } message: { shipment in
                Text("\(shipment.title) (\(shipment.number)) will be removed from Postfit. Your shipment with \(shipment.carrier.rawValue) isn't affected.")
            }
            .sheet(item: $editingBox) { BoxEditor(store: boxes, box: $0) }
            .sheet(item: $editingShipment) { ShipmentEditor(store: shipments, shipment: $0) }
        }
    }

    // MARK: Quick actions

    private var quickActions: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(alignment: .top, spacing: 8) {
                QuickAction(title: "Measure", icon: "ruler") { measure(false) }
                QuickAction(title: "Check Box", icon: "checkmark.seal") { measure(true) }
                QuickAction(title: "Track", icon: "location.magnifyingglass") { editingShipment = .blank }
                QuickAction(title: "Add Box", icon: "plus.square.on.square") { editingBox = .blank }
            }
        }
    }

    // MARK: Shipments

    private var shipmentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HubSectionHeader(title: "Shipments", icon: "location.magnifyingglass") {
                if !shipments.shipments.isEmpty {
                    NavigationLink("See All") { MyShipmentsView(store: shipments) }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    HubIcon(systemName: "location.magnifyingglass")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Track a package").font(.headline)
                        Text(shipments.active.isEmpty
                             ? "Save Canada Post, UPS and Purolator tracking numbers and open tracking in one tap."
                             : "\(shipments.active.count.formatted()) saved · tracking opens on the carrier's website")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)

                ForEach(shipments.active.prefix(2)) { shipment in
                    Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 18)
                    HStack(spacing: 12) {
                        CarrierMark(carrier: shipment.carrier, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(shipment.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(shipment.number).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button { track(shipment) } label: {
                            Label("Track", systemImage: "arrow.up.forward").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Track \(shipment.title)")
                        .accessibilityHint("Copies the tracking number and opens \(shipment.carrier.trackingHost)")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .shipmentSwipeActions(shipment, track: track,
                                          toggleArchive: { shipments.setArchived(shipment, true) },
                                          delete: { pendingDelete = shipment })
                }

                Button { editingShipment = .blank } label: {
                    Label("Track a Package", systemImage: "plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(18)
            }
            .hubCard()
        }
    }

    // MARK: My boxes

    private var boxesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HubSectionHeader(title: "My Boxes", icon: "shippingbox") {
                NavigationLink(boxes.boxes.isEmpty ? "Open" : "See All") {
                    MyBoxesView(store: boxes, object: object, padding: padding)
                }
            }
            if boxes.boxes.isEmpty {
                HStack(spacing: 14) {
                    HubIcon(systemName: "shippingbox")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reuse boxes you already have").font(.subheadline.weight(.semibold))
                        Text("Save their inside size and Postfit checks them against your item.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Add Box") { editingBox = .blank }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.glass)
                }
                .padding(18)
                .hubCard()
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(boxes.boxes) { box in
                            Button { editingBox = box } label: { BoxTile(box: box, fit: BoxFit(object: object, space: box.inside, padding: padding)) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Edits this box")
                        }
                        Button { editingBox = .blank } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "plus").font(.title3.weight(.semibold))
                                Text("Add Box").font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(PackagingAppearance.brand)
                            .frame(width: 110)
                            .frame(maxHeight: .infinity)
                            .background {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    // MARK: Carriers

    private var carriersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HubSectionHeader(title: "Browse by Carrier", icon: "truck.box") { EmptyView() }
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 12) {
                    carrierCards
                }
            }
        }
    }

    private var carrierCards: some View {
        ForEach(ShippingCarrier.browsingOrder) { carrier in
                NavigationLink {
                    if carrier == .canadaPost {
                        CanadaPostCategories(packages: packages, object: object, padding: padding, preview: preview)
                    } else {
                        CarrierSizeList(carrier: carrier,
                                        supplies: CarrierPackaging.supplies(for: carrier, catalog: packages),
                                        object: object, padding: padding, preview: preview)
                    }
                } label: {
                    CarrierHubCard(carrier: carrier, supplies: CarrierPackaging.supplies(for: carrier, catalog: packages))
                }
                .buttonStyle(.plain)
        }
    }

    // MARK: Guide

    private var guideSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HubSectionHeader(title: "Before You Ship", icon: "checklist") { EmptyView() }
            NavigationLink {
                PackingGuideView(checkPackedBox: { measure(true) })
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(PackingTopic.all.enumerated()), id: \.element.id) { index, topic in
                        HStack(spacing: 14) {
                            HubIcon(systemName: topic.icon, size: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(topic.id).font(.subheadline.weight(.semibold))
                                Text(topic.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        if index < PackingTopic.all.count - 1 {
                            Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 50)
                        }
                    }
                    HStack {
                        Text("Open packing guide").font(.subheadline.weight(.semibold)).foregroundStyle(PackagingAppearance.brand)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.top, 12)
                }
                .padding(18)
                .contentShape(RoundedRectangle(cornerRadius: HubCard.radius, style: .continuous))
                .hubCard()
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Hub pieces

/// Dark base with soft brand-coloured glows, so the Liquid Glass cards have colour to refract.
private struct HubBackground: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            PackagingAppearance.background
            if contrast != .increased {
                RadialGradient(colors: [PackagingAppearance.brand.opacity(0.30), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 460)
                RadialGradient(colors: [Color.indigo.opacity(0.28), .clear],
                               center: UnitPoint(x: 1, y: 0.45), startRadius: 0, endRadius: 420)
                RadialGradient(colors: [PackagingAppearance.brand.opacity(0.12), .clear],
                               center: .bottomLeading, startRadius: 0, endRadius: 380)
            }
        }
        .ignoresSafeArea()
    }
}

/// The Liquid Glass surface shared by Packaging cards. Increase Contrast falls back to a solid surface.
struct HubCard: ViewModifier {
    static let radius: CGFloat = 26
    var radius: CGFloat = HubCard.radius
    var tint: Color?
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if contrast == .increased {
            content.background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content.glassEffect(tint.map { .regular.tint($0.opacity(0.10)) } ?? .regular,
                                in: .rect(cornerRadius: radius))
        }
    }
}

extension View {
    func hubCard(radius: CGFloat = HubCard.radius, tint: Color? = nil) -> some View {
        modifier(HubCard(radius: radius, tint: tint))
    }
}

private struct HubSectionHeader<Trailing: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: icon)
                .labelStyle(HubHeaderLabelStyle())
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
                .font(.subheadline.weight(.semibold))
                .tint(PackagingAppearance.brand)
        }
        .padding(.horizontal, 4)
    }
}

private struct HubHeaderLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PackagingAppearance.brand)
            configuration.title
                .font(.title3.weight(.bold))
        }
    }
}

/// A tinted rounded-square symbol used at the start of card rows.
private struct HubIcon: View {
    let systemName: String
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: systemName)
            .font(size > 40 ? .title2 : .body)
            .foregroundStyle(PackagingAppearance.brand)
            .frame(width: size, height: size)
            .background(PackagingAppearance.brand.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A round Liquid Glass shortcut with a caption, used in the quick action row.
private struct QuickAction: View {
    let title: String
    let icon: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .title2) private var diameter = 60.0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(PackagingAppearance.brand)
                    .frame(width: diameter, height: diameter)
                    .glassEffect(.regular.interactive(), in: .circle)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}

/// The current item and the best-matching packaging, or a prompt to measure one.
private struct FitCheckCard: View {
    let object: Dimensions?
    let padding: Double
    let candidates: [FitCandidate]
    let packages: [PackageOption]
    let boxes: BoxStore
    let measure: (Bool) -> Void
    let preview: (PackageOption) -> Void
    @AppStorage("measure.paddingUnit") private var paddingUnit = "cm"

    var body: some View {
        if let object {
            let matches = candidates.filter(\.fits)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Current item", systemImage: "cube.transparent")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(PackagingAppearance.brand)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(PackagingAppearance.brand.opacity(0.16), in: Capsule())
                        Spacer()
                        Button("Change", systemImage: "pencil") { measure(false) }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                    Text(object.label)
                        .font(.system(.title, design: .rounded).bold())
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.top, 4)
                    Text(paddingSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    FitMeter(fitting: matches.count, total: candidates.count)
                        .padding(.top, 6)
                }
                .padding(20)

                Divider().overlay(Color.white.opacity(0.08))

                VStack(alignment: .leading, spacing: 12) {
                    Text(matches.isEmpty ? "No listed box fits" : "Best matches")
                        .font(.subheadline.weight(.semibold))
                    if matches.isEmpty {
                        Text("Try less padding if it's safe, a box of your own, or Canada Post Parcel, which allows much larger packages.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(matches.prefix(3)) { candidate in
                            CandidateRow(candidate: candidate)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)

                NavigationLink {
                    FitResultsView(object: object, padding: padding, candidates: candidates,
                                   measure: measure, preview: preview)
                } label: {
                    Label("Find Packaging", systemImage: "shippingbox")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding([.horizontal, .bottom], 20)
            }
            .hubCard(tint: PackagingAppearance.brand)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                HubIcon(systemName: "ruler", size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("What are you shipping?").font(.system(.title2, design: .rounded).bold())
                    Text("Measure your item and Postfit checks it, plus padding, against carrier packaging and your own boxes.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { measure(false) } label: {
                    Label("Measure an Item", systemImage: "ruler")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                Text("You can also scan it with Measure in the tab bar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .hubCard(tint: PackagingAppearance.brand)
        }
    }

    private var paddingSummary: String {
        let value = paddingUnit == "in" ? padding / 2.54 : padding
        let amount = value.formatted(.number.precision(.fractionLength(0...2))) + (paddingUnit == "in" ? " in" : " cm")
        guard let object else { return "" }
        let needed = Dimensions(length: object.length + 2 * padding, width: object.width + 2 * padding,
                                height: object.height + 2 * padding)
        return padding > 0
            ? "\(amount) padding per side · needs \(needed.label) of space"
            : "No padding · add some in Measure if your item needs cushioning"
    }
}

/// A capsule bar showing how many packaging options fit the current item.
private struct FitMeter: View {
    let fitting: Int
    let total: Int

    private var fraction: Double { total > 0 ? Double(fitting) / Double(total) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(fitting.formatted())
                    .font(.system(.title3, design: .rounded).bold())
                    .foregroundStyle(fitting > 0 ? PackagingAppearance.brand : .orange)
                Text("of \(total.formatted()) options fit by dimensions")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            Capsule()
                .fill(.white.opacity(0.10))
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(fitting > 0 ? PackagingAppearance.brand : .orange)
                            .frame(width: max(6, proxy.size.width * fraction))
                    }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fitting) of \(total) options fit by dimensions")
    }
}

private struct CandidateRow: View {
    let candidate: FitCandidate
    var showsVerdict = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().fill(candidate.tint).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name).font(.subheadline.weight(.medium))
                Text(sourceLabel + " · " + candidate.space.label)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if showsVerdict {
                    BoxFitLabel(fit: candidate.fit, tint: candidate.tint).font(.caption.weight(.medium))
                }
            }
            Spacer(minLength: 0)
            if !showsVerdict, case .fits(let spare) = candidate.fit {
                Text("+\(BoxFit.centimetres(spare))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(BoxFit.centimetres(spare)) to spare")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var sourceLabel: String {
        switch candidate.source {
        case .carrier(_, let carrier): carrier.rawValue
        case .box: "My box · inside"
        }
    }
}

private struct BoxTile: View {
    let box: SavedBox
    let fit: BoxFit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "shippingbox.fill").foregroundStyle(PackagingAppearance.brand).accessibilityHidden(true)
            Text(box.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(box.inside.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            BoxFitLabel(fit: fit, compact: true).font(.caption.weight(.semibold))
        }
        .padding(14)
        .frame(width: 170, alignment: .leading)
        .frame(minHeight: 128, alignment: .topLeading)
        .hubCard(radius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// Carrier logos display directly on the card background.
struct CarrierLogoPlate: View {
    let carrier: ShippingCarrier
    @ScaledMetric(relativeTo: .title2) private var height = 56.0

    var body: some View {
        Group {
            if carrier == .purolator {
                PurolatorIcon()
                    .aspectRatio(448.0 / 312.0, contentMode: .fit)
            } else {
                Image(carrier.logoAsset)
                    .resizable()
                    .scaledToFit()
            }
        }
        .padding(8)
        .frame(width: height, height: height)
        .accessibilityHidden(true)
    }
}

/// Compact Purolator symbol, without the wordmark.
private struct PurolatorIcon: View {
    var body: some View {
        GeometryReader { geometry in
            let sx = geometry.size.width / 448
            let sy = geometry.size.height / 312
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 44 * sx, y: 189 * sy))
                    path.addQuadCurve(to: CGPoint(x: 38 * sx, y: 211 * sy),
                                     control: CGPoint(x: 27 * sx, y: 189 * sy))
                    path.addLine(to: CGPoint(x: 117 * sx, y: 289 * sy))
                    path.addLine(to: CGPoint(x: 164 * sx, y: 189 * sy))
                    path.closeSubpath()
                    path.move(to: CGPoint(x: 345 * sx, y: 42 * sy))
                    path.addLine(to: CGPoint(x: 448 * sx, y: 42 * sy))
                    path.addLine(to: CGPoint(x: 338 * sx, y: 283 * sy))
                    path.addQuadCurve(to: CGPoint(x: 297 * sx, y: 312 * sy),
                                     control: CGPoint(x: 327 * sx, y: 312 * sy))
                    path.addLine(to: CGPoint(x: 219 * sx, y: 312 * sy))
                    path.closeSubpath()
                }
                .fill(Color(red: 0.02, green: 0.33, blue: 0.60))
                Path { path in
                    path.move(to: CGPoint(x: 139 * sx, y: 312 * sy))
                    path.addLine(to: CGPoint(x: 253 * sx, y: 68 * sy))
                    path.addQuadCurve(to: CGPoint(x: 293 * sx, y: 42 * sy),
                                     control: CGPoint(x: 266 * sx, y: 42 * sy))
                    path.addLine(to: CGPoint(x: 312 * sx, y: 42 * sy))
                    path.addLine(to: CGPoint(x: 187 * sx, y: 312 * sy))
                    path.closeSubpath()
                }
                .fill(Color(red: 0.94, green: 0.20, blue: 0.14))
            }
        }
    }
}

private struct CarrierHubCard: View {
    let carrier: ShippingCarrier
    let supplies: [CarrierSupply]
    @Environment(\.colorSchemeContrast) private var contrast

    private var description: String {
        switch carrier {
        case .canadaPost: "Mailing categories, flat-rate boxes and size limits, with a life-size AR preview."
        case .ups: "Express boxes, envelopes, paks and a tube, with published sizes."
        case .purolator: "Express box, envelope and pack, with sizes where they're published."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                CarrierLogoPlate(carrier: carrier)
                Text(carrier.rawValue)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
            Text(description)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        // Clear Liquid Glass with a faint brand-coloured reflection from the logo corner, so carriers read
        // as different without colouring the text area. Increase Contrast uses a plain solid surface.
        .background {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(PackagingAppearance.surface)
            } else {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [carrier.color.opacity(0.22), carrier.color.opacity(0.05), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .glassEffect(contrast == .increased ? .identity : .regular.tint(carrier.color.opacity(0.06)).interactive(),
                     in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }


}

// MARK: - Fit results

struct FitResultsView: View {
    let object: Dimensions
    let padding: Double
    let candidates: [FitCandidate]
    let measure: (Bool) -> Void
    let preview: (PackageOption) -> Void

    private var packed: Dimensions {
        Dimensions(length: object.length + 2 * padding, width: object.width + 2 * padding, height: object.height + 2 * padding)
    }
    private var ownBoxes: [FitCandidate] { candidates.filter { if case .box = $0.source { true } else { false } } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your item").font(.caption.weight(.semibold)).foregroundStyle(PackagingAppearance.brand)
                    Text(object.label).font(.title2.bold()).monospacedDigit()
                    Text("With padding it needs \(packed.label) of space inside the box.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                complianceCard

                if !ownBoxes.isEmpty {
                    resultSection("My Boxes", note: "Compared with the inside size you saved.", items: ownBoxes)
                }
                ForEach(ShippingCarrier.browsingOrder) { carrier in
                    let items = candidates.filter { if case .carrier(_, carrier) = $0.source { true } else { false } }
                    if !items.isEmpty {
                        resultSection(carrier.rawValue, note: "Listed (published) dimensions.", items: items)
                    }
                }

                Text("A listed-size match doesn't guarantee your item fits. Box walls, inserts and your item's shape reduce the usable space, so check before you pack. This is a fit check, not carrier approval: your sealed package must also meet the carrier's size and weight limits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
            .padding(.bottom, 88)
        }
        .background(HubBackground())
        .navigationTitle("Packaging Fit")
    }

    /// Carrier size limits apply to the sealed package, so this estimate is clearly separated from fit.
    private var complianceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Carrier size estimate", systemImage: "ruler")
                .font(.subheadline.weight(.semibold))
            if let category = smallestCanadaPostCategory(for: packed) {
                Text("Item plus padding falls within Canada Post \(category.packagingTitle) size limits.")
            } else {
                Text("Item plus padding exceeds Canada Post's domestic parcel size limits.").foregroundStyle(.orange)
            }
            Text("Box walls add to this. Measure your sealed package to confirm it against the carrier's limits and weight.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Check My Packed Box", systemImage: "shippingbox") { measure(true) }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.glass)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hubCard()
    }

    private func resultSection(_ title: String, note: String, items: [FitCandidate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .center, spacing: 12) {
                        CandidateRow(candidate: item, showsVerdict: true)
                        if case .carrier(let package, _) = item.source {
                            Button { preview(package) } label: {
                                Image(systemName: "arkit").font(.body)
                            }
                            .buttonStyle(.glass)
                            .accessibilityLabel("Preview \(item.name) in AR")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    if index < items.count - 1 {
                        Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 36)
                    }
                }
            }
            .hubCard()
        }
    }
}
