import SwiftUI

private let accent = Color(red: 0, green: 0.77, blue: 0.94)
private let selectedNavColor = Color(red: 70 / 255, green: 203 / 255, blue: 1)
private let navy = Color(red: 0.15, green: 0.25, blue: 0.33)
struct ContentView: View {
    @State private var catalog = CatalogStore()
    @State private var saved = SavedMeasurements()
    @State private var tab = "Measure"
    @State private var manual = false
    @State private var pointsMode = false
    @State private var legacyAuto = true
    @State private var automatic = true
    @State private var homeScan = true
    @State private var packedBox = false
    @State private var packedWeight = ""
    @State private var scannedBox = false
    @State private var length = ""
    @State private var width = ""
    @State private var height = ""
    @State private var padding = "0.5"
    @AppStorage("measure.defaultPadding") private var defaultPadding = 0.5
    @AppStorage("shipping.preferredCarrier") private var preferredCarrier = ShippingCarrier.canadaPost
    @State private var name = ""
    @State private var selected: PackageOption?
    @State private var previewRequest = UUID()
    @State private var showSave = false
    @State private var deleteItem: SavedMeasurement?
    @FocusState private var editing: Bool
    private func number(_ value: String) -> Double? { Double(value.replacingOccurrences(of: ",", with: ".")) }
    private var object: Dimensions? {
        guard let l = number(length), let w = number(width), let h = number(height) else { return nil }
        let d = Dimensions(length: l, width: w, height: h)
        return d.valid ? d : nil
    }
    private var valid: Bool { object != nil && (0...100).contains(number(padding) ?? -1) }
    private var cameraVisible: Bool { tab == "Measure" && !manual }
    var body: some View {
        ZStack {
            if cameraVisible {
                Group {
                    if pointsMode {
                        PointsMeasure(complete: { size in
                            length = String(size.length)
                            width = String(size.width)
                            height = String(size.height)
                            padding = "0"
                            name = ""
                            showSave = true
                        }, enterDimensions: {
                            pointsMode = false
                            manual = true
                        })
                    } else if automatic && !legacyAuto {
                        CornerScan(complete: { dimensions in
                            length = String(dimensions.length)
                            width = String(dimensions.width)
                            height = String(dimensions.height)
                            padding = "0"
                            name = ""
                            showSave = true
                        })
                    } else if automatic {
                        GuidedScanner(complete: { dimensions in
                            length = String(dimensions.length)
                            width = String(dimensions.width)
                            height = String(dimensions.height)
                            padding = "0"
                            name = ""
                            showSave = true
                        })
                    } else {
                        PackagingOverlay(packages: catalog.packages, requestedPackage: selected, requestID: previewRequest)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if tab == "Measure" {
                        manualView
                    } else if tab == "Saved" {
                        savedView
                    } else if tab == "Profile" {
                        ProfileView(saved: saved)
                    } else {
                        packagingView
                    }
                }
            }
        }
        .background(tab == "Packaging" ? PackagingAppearance.background : navy).foregroundStyle(.white)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) {
                nav("Packaging", icon: "shippingbox")
                measurementMenu
                nav("Home", icon: "viewfinder")
                nav("Saved", icon: "bookmark")
                nav("Profile", icon: "person.crop.circle")
            }
            .buttonStyle(.plain)
            .padding(4)
            .background {
                if tab == "Packaging" {
                    Capsule().fill(PackagingAppearance.surface)
                } else {
                    Capsule().fill(.regularMaterial)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .offset(y: 6)
        }
        // Keep the floating tab bar at the bottom while typing in Account, so it doesn't ride up over the keyboard.
        .ignoresSafeArea(.keyboard, edges: tab == "Profile" ? .bottom : [])
        .tint(accent).preferredColorScheme(.dark)
        .task { await catalog.refresh() }
        .onAppear { padding = String(defaultPadding) }
        .onChange(of: defaultPadding) { _, value in padding = String(value) }
        .alert("Save measurement", isPresented: $showSave) {
            TextField("Name, e.g. Ceramic mug", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let object, let p = number(padding), saved.save(name: name, dimensions: object, padding: p) { tab = "Saved" }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: { Text("Stored on this phone. Reopen it anytime to compare current packaging.") }
        .alert("Delete measurement?", isPresented: Binding(get: { deleteItem != nil }, set: { if !$0 { deleteItem = nil } })) {
            Button("Cancel", role: .cancel) { deleteItem = nil }
            Button("Delete", role: .destructive) { if let item = deleteItem { saved.delete(item) }; deleteItem = nil }
        }
        .alert("Storage error", isPresented: Binding(get: { saved.error != nil }, set: { if !$0 { saved.error = nil } })) { Button("OK") { saved.error = nil } } message: { Text(saved.error ?? "") }
    }
    private var measurementMenu: some View {
        Menu {
            Button("Box Scan", systemImage: "viewfinder") {
                legacyAuto = false
                pointsMode = false
                homeScan = false
                editing = false
                tab = "Measure"
                manual = false
                automatic = true
            }
            Button("Auto · all shapes", systemImage: "viewfinder") {
                legacyAuto = true
                pointsMode = false
                homeScan = false
                editing = false
                tab = "Measure"
                manual = false
                automatic = true
            }
            Button("Points", systemImage: "ruler") {
                editing = false
                tab = "Measure"
                manual = false
                pointsMode = true
                homeScan = false
                automatic = false
            }
            Button("Manual", systemImage: "square.and.pencil") {
                pointsMode = false
                manual = true
                automatic = false
                tab = "Measure"
            }
        } label: {
            navigationLabel("Measure", icon: "ruler", isSelected: tab == "Measure" && (manual || pointsMode || (automatic && !homeScan)))
        }
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(tab == "Measure" && (manual || pointsMode || (automatic && !homeScan)) ? .isSelected : [])
    }

    private func navigationLabel(_ title: String, icon: String, isSelected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 25))
                .frame(width: 30, height: 30)
                .foregroundStyle(isSelected ? selectedNavColor : .white.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .foregroundStyle(.white.opacity(0.8))
        .background(isSelected ? Color.white.opacity(0.1) : .clear, in: Capsule())
    }

    private func nav(_ title: String, icon: String) -> some View {
        let isSelected = (tab == title && title != "Measure") || (title == "Home" && tab == "Measure" && !manual && !pointsMode && (!automatic || homeScan))
        return Button {
            pointsMode = false
            editing = false
            tab = title == "Home" ? "Measure" : title
            if title == "Home" {
                legacyAuto = true
                manual = false
                automatic = true
                homeScan = true
                selected = nil
            }
        } label: {
            navigationLabel(title, icon: icon, isSelected: isSelected)
        }
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func usePackedDimensions(_ dimensions: Dimensions, scanned: Bool) {
        length = String(dimensions.length)
        width = String(dimensions.width)
        height = String(dimensions.height)
        packedWeight = ""
        packedBox = true
        scannedBox = scanned
        automatic = false
        manual = true
    }

    private var manualView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("What are you measuring?", selection: $packedBox) {
                    Text("Item to pack").tag(false)
                    Text("My packed box").tag(true)
                }.pickerStyle(.segmented)
                Text(packedBox ? "Your own packaging" : "Your measurement").font(.title2.bold())
                ShippingEstimateButton(carrier: preferredCarrier)
                Text(packedBox ? "Enter the sealed package’s outer dimensions in centimetres." : "Enter or correct dimensions in centimetres.")
                    .foregroundStyle(.secondary)
                if packedBox && scannedBox {
                    Text("Estimated from LiDAR. Verify all sides with a ruler, especially near a limit. Camera scanning cannot weigh a package.")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack { field("Length", text: $length); field("Width", text: $width); field("Height", text: $height) }
                if packedBox {
                    field("Packed weight (grams)", text: $packedWeight)
                    if !packedWeight.isEmpty && (number(packedWeight).map { $0.isFinite && $0 > 0 } != true) {
                        Text("Enter a positive weight in grams.").font(.caption).foregroundStyle(.orange)
                    }
                    if let object {
                        ShippingCategoryResults(size: object, grams: packedWeight.isEmpty ? nil : (number(packedWeight) ?? -1))
                    } else {
                        Text("Enter all three dimensions to compare shipping categories.").font(.callout)
                    }
                    Button("Save measurement", systemImage: "bookmark") { editing = false; name = ""; showSave = true }
                        .buttonStyle(DarkActionButtonStyle()).disabled(!valid)
                    Button("Scan my box", systemImage: "viewfinder") { editing = false; automatic = true; manual = false }
                        .buttonStyle(DarkActionButtonStyle())
                } else {
                    field("Padding per side (cm)", text: $padding)
                    Text("Dimensions: 0–1,000 cm, above zero. Padding: 0–100 cm.").font(.caption).foregroundStyle(.secondary)
                    Button("Find packaging", systemImage: "shippingbox") { editing = false; tab = "Packaging" }.buttonStyle(DarkActionButtonStyle()).disabled(!valid)
                    Button("Save measurement", systemImage: "bookmark") { editing = false; name = ""; showSave = true }.buttonStyle(DarkActionButtonStyle()).disabled(!valid)
                }
            }.padding(24)
        }.scrollDismissesKeyboard(.interactively)
    }
    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.caption)
            TextField(label, text: text).textFieldStyle(.roundedBorder).focused($editing)
            #if os(iOS)
                .keyboardType(.decimalPad)
            #endif
        }
    }
    private var savedView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Saved measurements").font(.title2.bold())
                Text("On this phone · ready for your next shipment").font(.caption).foregroundStyle(.secondary)
                if saved.items.isEmpty {
                    ContentUnavailableView("Room for your favourites", systemImage: "bookmark", description: Text("Save a measurement from Manual to reuse it here."))
                    Button("Measure an object") {
                        tab = "Measure"
                        manual = true
                        automatic = false
                        packedBox = false
                    }
                    .buttonStyle(DarkActionButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                ForEach(saved.items) { item in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.name).font(.headline)
                        Text(item.dimensions.label)
                        Text("Padding \(item.padding.formatted()) cm per side · \(item.date.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Use measurement") {
                                length = String(item.dimensions.length); width = String(item.dimensions.width); height = String(item.dimensions.height); padding = String(item.padding)
                                selected = .preview(name: item.name, carrier: preferredCarrier, dimensions: item.dimensions)
                                previewRequest = UUID()
                                pointsMode = false
                                automatic = false
                                manual = false
                                homeScan = false
                                packedBox = false
                                tab = "Measure"
                            }.buttonStyle(DarkActionButtonStyle())
                            Spacer()
                            Button(role: .destructive) { deleteItem = item } label: { Image(systemName: "trash").padding(10) }.accessibilityLabel("Delete \(item.name)")
                        }
                    }.padding().background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                }
            }.padding(24)
        }
    }
    private var packagingView: some View {
        CarrierPackagingView(packages: catalog.packages, object: valid ? object : nil,
                             padding: number(padding) ?? 0, measure: { packed in
            pointsMode = false
            editing = false
            tab = "Measure"
            manual = true
            automatic = false
            packedBox = packed
        }) {
            pointsMode = false
            selected = $0
            previewRequest = UUID()
            editing = false
            automatic = false
            manual = false
            tab = "Measure"
        }
    }
}
