import SwiftUI
import Observation

/// A box the person already owns. Inside dimensions drive the fit check; outside dimensions,
/// when entered, are what carriers measure.
struct SavedBox: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var inside: Dimensions
    var outside: Dimensions?
    var added = Date()
}

/// Locally stored boxes, kept beside saved measurements in Application Support.
@MainActor @Observable final class BoxStore {
    private(set) var boxes: [SavedBox] = []
    var error: String?
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Postfit/boxes.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { boxes = try JSONDecoder().decode([SavedBox].self, from: Data(contentsOf: url)) }
        catch { self.error = "Your boxes could not be read. Your file has been kept." }
    }

    @discardableResult func save(_ box: SavedBox) -> Bool {
        var next = boxes
        if let index = next.firstIndex(where: { $0.id == box.id }) { next[index] = box } else { next.insert(box, at: 0) }
        return persist(next)
    }

    @discardableResult func delete(_ box: SavedBox) -> Bool { persist(boxes.filter { $0.id != box.id }) }

    private func persist(_ next: [SavedBox]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: url, options: .atomic)
            boxes = next
            error = nil
            return true
        } catch {
            self.error = "Could not save your boxes. Please try again."
            return false
        }
    }
}

// MARK: - Fit check

/// A dimensional check only: shape, wall thickness and clearance can still change the real fit.
enum BoxFit: Equatable {
    case fits(spare: Double)
    case tooSmall(short: Double)
    case needsItem

    init(object: Dimensions?, space: Dimensions, padding: Double) {
        guard let object, let result = FitCalculator.assess(object: object, package: space, padding: padding) else {
            self = .needsItem
            return
        }
        let tightest = result.clearance.min() ?? 0
        self = result.fits ? .fits(spare: max(0, tightest)) : .tooSmall(short: -tightest)
    }

    static func centimetres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " cm"
    }
}

/// The smallest Canada Post category whose maximum size an outside size stays within,
/// using the app's existing domestic limits.
func smallestCanadaPostCategory(for outside: Dimensions) -> ShippingCategory? {
    ShippingCategory.allCases.first { ShippingLimits.withinMaximum(outside, category: $0) }
}

struct BoxFitLabel: View {
    let fit: BoxFit
    var tint: Color = PackagingAppearance.brand
    var compact = false

    var body: some View {
        switch fit {
        case .fits(let spare):
            Label(compact ? "Fits" : "Fits by dimensions · \(BoxFit.centimetres(spare)) to spare",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(tint)
        case .tooSmall(let short):
            Label(compact ? "Too small" : "Too small · \(BoxFit.centimetres(short)) short on one side",
                  systemImage: "xmark.circle.fill")
                .foregroundStyle(.orange)
        case .needsItem:
            Label(compact ? "No item yet" : "Measure an item to compare", systemImage: "ruler")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - My Boxes

struct MyBoxesView: View {
    let store: BoxStore
    let object: Dimensions?
    let padding: Double
    @State private var editing: SavedBox?
    @State private var pendingDelete: SavedBox?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Boxes you already own, ready to reuse. Postfit compares your current item, plus padding, with each box's inside size.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if store.boxes.isEmpty {
                    ContentUnavailableView {
                        Label("No boxes yet", systemImage: "shippingbox")
                    } description: {
                        Text("Add a box you have at home with its inside measurements, and Postfit will tell you whether your item fits.")
                    } actions: {
                        Button("Add Box", systemImage: "plus") { editing = SavedBox.blank }
                            .buttonStyle(.glassProminent)
                    }
                    .padding(.vertical, 24)
                } else {
                    ForEach(store.boxes) { box in
                        SavedBoxCard(box: box, fit: BoxFit(object: object, space: box.inside, padding: padding),
                                     edit: { editing = box }, delete: { pendingDelete = box })
                    }
                    Text("A dimensional check can't guarantee a real fit: the item's shape, the box's wall thickness and room for cushioning all matter.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
            .padding(.bottom, 88)
        }
        .background(PackagingAppearance.background.ignoresSafeArea())
        .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
        .navigationTitle("My Boxes")
        .toolbar {
            if !store.boxes.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Box", systemImage: "plus") { editing = SavedBox.blank }
                }
            }
        }
        .sheet(item: $editing) { BoxEditor(store: store, box: $0) }
        .alert("Delete \(pendingDelete?.name ?? "box")?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { box in
            Button("Delete Box", role: .destructive) { store.delete(box); pendingDelete = nil }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the box from Postfit on this iPhone.")
        }
        .alert("Box error", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}

extension SavedBox {
    static var blank: SavedBox { SavedBox(name: "", inside: Dimensions(length: 0, width: 0, height: 0)) }
}

private struct SavedBoxCard: View {
    let box: SavedBox
    let fit: BoxFit
    let edit: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(PackagingAppearance.brand)
                    .accessibilityHidden(true)
                Text(box.name).font(.headline)
                Spacer()
                Menu {
                    Button("Edit", systemImage: "pencil", action: edit)
                    Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 44, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Options for \(box.name)")
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Inside").foregroundStyle(.secondary)
                    Text(box.inside.label).monospacedDigit()
                }
                GridRow {
                    Text("Outside").foregroundStyle(.secondary)
                    Text(box.outside?.label ?? "Not added")
                        .monospacedDigit()
                        .foregroundStyle(box.outside == nil ? .secondary : .primary)
                }
            }
            .font(.subheadline)

            Divider().overlay(Color.white.opacity(0.08))

            VStack(alignment: .leading, spacing: 6) {
                BoxFitLabel(fit: fit).font(.subheadline.weight(.medium))
                if let outside = box.outside {
                    if let category = smallestCanadaPostCategory(for: outside) {
                        Text("Outside size is within Canada Post \(category.packagingTitle) size limits. Weight still applies.")
                    } else {
                        Text("Outside size exceeds Canada Post's domestic parcel size limits.")
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("Add outside dimensions to check carrier size limits.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: edit)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Edit", edit)
        .accessibilityAction(named: "Delete", delete)
    }
}

// MARK: - Editor

/// Digits and one decimal point, with at most four whole digits and two decimals.
enum DecimalInput {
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
                    guard whole < 4 else { continue }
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

    static func text(_ value: Double) -> String {
        value > 0 ? value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) : ""
    }
}

private struct DimensionDraft: Equatable {
    var length = ""
    var width = ""
    var height = ""

    init() {}
    init(_ size: Dimensions?) {
        guard let size else { return }
        length = DecimalInput.text(size.length)
        width = DecimalInput.text(size.width)
        height = DecimalInput.text(size.height)
    }

    var isEmpty: Bool { length.isEmpty && width.isEmpty && height.isEmpty }
    var dimensions: Dimensions? {
        guard let l = Double(length), let w = Double(width), let h = Double(height) else { return nil }
        let size = Dimensions(length: l, width: w, height: h)
        return size.valid ? size : nil
    }
}

struct BoxEditor: View {
    let store: BoxStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SavedBox
    @State private var name: String
    @State private var inside: DimensionDraft
    @State private var outside: DimensionDraft
    @State private var includeOutside: Bool
    @State private var confirmDelete = false
    private let isNew: Bool

    init(store: BoxStore, box: SavedBox) {
        self.store = store
        isNew = !store.boxes.contains { $0.id == box.id }
        _draft = State(initialValue: box)
        _name = State(initialValue: box.name)
        _inside = State(initialValue: box.inside.valid ? DimensionDraft(box.inside) : DimensionDraft())
        _outside = State(initialValue: DimensionDraft(box.outside))
        _includeOutside = State(initialValue: box.outside != nil)
    }

    private var cleanName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)) }
    /// Outside can't be smaller than inside on any matching side once both are sorted.
    private var outsideTooSmall: Bool {
        guard includeOutside, let inner = inside.dimensions, let outer = outside.dimensions else { return false }
        return zip(inner.axes.sorted(), outer.axes.sorted()).contains { $0 > $1 + 0.000001 }
    }
    private var canSave: Bool {
        !cleanName.isEmpty && inside.dimensions != nil
            && (!includeOutside || (outside.dimensions != nil && !outsideTooSmall))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Shoebox, Medium mover", text: $name)
                }
                Section {
                    DimensionFields(draft: $inside)
                } header: {
                    Text("Inside · usable space")
                } footer: {
                    Text("Measure inside the box, wall to wall. Postfit uses this to check whether your item fits.")
                }
                Section {
                    Toggle("Add outside dimensions", isOn: $includeOutside.animation())
                    if includeOutside {
                        DimensionFields(draft: $outside)
                    }
                } header: {
                    Text("Outside · optional")
                } footer: {
                    if outsideTooSmall {
                        Label("Outside dimensions can't be smaller than inside dimensions.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    } else {
                        Text("Carriers measure the outside of a sealed package. Add it to check carrier size limits.")
                    }
                }
                if !isNew {
                    Section {
                        Button("Delete Box", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PackagingAppearance.background)
            .navigationTitle(isNew ? "New Box" : "Edit Box")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).fontWeight(.semibold).disabled(!canSave)
                }
            }
            .alert("Delete this box?", isPresented: $confirmDelete) {
                Button("Delete Box", role: .destructive) { if store.delete(draft) { dismiss() } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .tint(PackagingAppearance.brand)
        .presentationBackground(PackagingAppearance.background)
        .interactiveDismissDisabled()
    }

    private func save() {
        guard let inner = inside.dimensions else { return }
        var box = draft
        box.name = cleanName
        box.inside = inner
        box.outside = includeOutside ? outside.dimensions : nil
        if store.save(box) { dismiss() }
    }
}

private struct DimensionFields: View {
    @Binding var draft: DimensionDraft

    var body: some View {
        HStack(spacing: 10) {
            field("Length", text: $draft.length)
            field("Width", text: $draft.width)
            field("Height", text: $draft.height)
        }
        .padding(.vertical, 4)
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField("0", text: text)
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
                Text("cm").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) in centimetres")
        .onChange(of: text.wrappedValue) { _, value in
            let clean = DecimalInput.sanitized(value)
            if clean != value { text.wrappedValue = clean }
        }
    }
}
