import SwiftUI
#if os(iOS)
import ARKit
import RealityKit
import AVFoundation

struct GuidedScanner: View {
    let complete: (Dimensions) -> Void
    @State private var scanner = AutomaticScanner()
    @State private var allowed = false
    @State private var checked = false
    @State private var adjusting = false
    @State private var adjustmentCategory: ShippingCategory?
    @State private var sizeLimitMessage: String?
    @State private var showBoundsGuide = true
    @State private var resultCard = 0
    @State private var draggingCards = false
    @State private var resultCardHeight: CGFloat = 150
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            if allowed && AutomaticScanner.supported && phase == .active {
                AutomaticCamera(scanner: scanner)
                    .overlay {
                        Canvas { context, _ in
                            var boundary = Path()
                            for index in stride(from: 0, to: scanner.objectBoundary.count - scanner.objectBoundary.count % 2, by: 2) {
                                boundary.move(to: scanner.objectBoundary[index])
                                boundary.addLine(to: scanner.objectBoundary[index + 1])
                            }
                            context.stroke(boundary, with: .color(.cyan), lineWidth: 2)
                            for point in scanner.edgePoints {
                                let dot = Path(ellipseIn: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2))
                                context.fill(dot, with: .color(.orange))
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .overlay {
                        if showBoundsGuide {
                            GeometryReader { geometry in
                                let bounds = ScanFocus.rect(in: geometry.size)
                                VStack(spacing: 12) {
                                    ScanBoundsAnimation()
                                        .frame(width: 240, height: 180)
                                        .clipped()
                                    Text("Centre your item")
                                        .font(.subheadline.weight(.semibold))
                                        .multilineTextAlignment(.center)
                                        .padding(10)
                                        .background(.ultraThinMaterial, in: Capsule())
                                }
                                .position(x: bounds.midX, y: bounds.midY + 24)
                            }
                            .allowsHitTesting(false)
                            .transition(.opacity)
                            .task {
                                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                                withAnimation(.easeOut(duration: 0.6)) { showBoundsGuide = false }
                            }
                        }
                    }
                    .ignoresSafeArea()
            } else {
                ContentUnavailableView(
                    AutomaticScanner.supported ? "Camera access" : "LiDAR required",
                    systemImage: "viewfinder",
                    description: Text(AutomaticScanner.supported
                        ? "Allow camera access to scan an object automatically."
                        : "Automatic object measurement needs a LiDAR-equipped iPhone or iPad. Use Manual to enter dimensions; Try packaging still works on AR-compatible devices.")
                )
                if checked && !allowed && AutomaticScanner.supported {
                    VStack {
                        Spacer()
                        Button("Camera settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }.buttonStyle(DarkActionButtonStyle()).padding()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if allowed && AutomaticScanner.supported {
                VStack(spacing: 12) {
                    if !adjusting, scanner.stage == .result, let size = scanner.reading {
                        TabView(selection: $resultCard) {
                            Group {
                                if scanner.carrier == .canadaPost {
                                    ScanCategoryNotice(size: size)
                                } else {
                                    carrierRecommendation(size: size)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: ResultCardHeight.self, value: geometry.size.height)
                            })
                            .tag(0)

                            HStack(spacing: 16) {
                                Image(systemName: "shippingbox")
                                    .font(.largeTitle)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Keep your item protected").font(.headline)
                                    Text("Bubble wrap, cardboard and other protection may require a larger package.")
                                        .font(.subheadline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(Color(red: 43 / 255, green: 48 / 255, blue: 56 / 255), in: RoundedRectangle(cornerRadius: 22))
                            .fixedSize(horizontal: false, vertical: true)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: ResultCardHeight.self, value: geometry.size.height)
                            })
                            .tag(1)
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .frame(height: resultCardHeight)
                        .onPreferenceChange(ResultCardHeight.self) { height in
                            if height > 0 { resultCardHeight = height }
                        }
                        .contentShape(Rectangle())
                        .highPriorityGesture(DragGesture(minimumDistance: 15)
                            .onChanged { _ in draggingCards = true }
                            .onEnded { gesture in
                                let horizontal = gesture.translation.width
                                if abs(horizontal) > 30 && abs(horizontal) > abs(gesture.translation.height) {
                                    // Either direction returns to the other card, including at the page ends.
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                                        resultCard = resultCard == 0 ? 1 : 0
                                    }
                                }
                                draggingCards = false
                            })
                        .accessibilityAction(named: "Show other card") {
                            resultCard = resultCard == 0 ? 1 : 0
                        }
                        .task(id: "\(resultCard)-\(draggingCards)-\(scanner.carrier.rawValue)-\(phase)") {
                            guard !draggingCards, phase == .active else { return }
                            do { try await Task.sleep(for: .seconds(8)) } catch { return }
                            guard !Task.isCancelled else { return }
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) {
                                resultCard = resultCard == 0 ? 1 : 0
                            }
                        }
                        .onAppear { resultCard = 0 }

                    }
                    VStack(spacing: 8) {
                    Picker("Carrier", selection: $scanner.carrier) {
                        ForEach(ShippingCarrier.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if scanner.stage == .result, !scanner.message.isEmpty {
                        Text(scanner.message).font(.subheadline).multilineTextAlignment(.center)
                    }
                    if let reading = scanner.reading {
                        Text(reading.label).font(.title3.monospacedDigit().bold())
                    }
                    if adjusting, let reading = scanner.reading {
                        ForEach(ShippingAxis.allCases) { axis in
                            VStack(spacing: 4) {
                                HStack {
                                    Text(axis.rawValue)
                                    Spacer()
                                    Text("\(axis.value(in: reading).formatted(.number.precision(.fractionLength(0...2)))) cm")
                                }.font(.caption)
                                let maximum = adjustmentCategory.map {
                                    ShippingLimits.sliderMaximum(axis, size: reading, category: $0)
                                } ?? max(100, axis.value(in: reading))
                                Slider(value: Binding(
                                    get: { axis.value(in: scanner.reading ?? reading) },
                                    set: { value in
                                        scanner.adjust(to: axis.replacing(in: scanner.reading ?? reading, with: min(maximum, value)))
                                        sizeLimitMessage = value >= maximum - 0.001
                                            ? adjustmentCategory.map { ShippingLimits.limitMessage(for: $0) } : nil
                                    }
                                ), in: 0.1...max(0.1001, maximum))
                                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                                    if gesture.translation.width > 0,
                                       axis.value(in: scanner.reading ?? reading) >= maximum - 0.001,
                                       let adjustmentCategory {
                                        sizeLimitMessage = ShippingLimits.limitMessage(for: adjustmentCategory)
                                    }
                                })
                                .accessibilityLabel(axis.rawValue)
                            }
                        }
                    }
                    if adjusting, let sizeLimitMessage {
                        Text(sizeLimitMessage).font(.subheadline).foregroundStyle(.orange)
                    }
                    if scanner.stage != .result {
                        HStack(spacing: 8) {
                            ProgressView().tint(.cyan)
                            Text(scanner.objectBoundary.isEmpty ? "Looking for an object" : scanner.stage == .surface ? "Object found · locating support" : "Object found · measuring inside outline")
                                .font(.caption)
                        }
                    }
                    HStack {
                        Button("Reset") { adjusting = false; scanner.reset() }.buttonStyle(DarkActionButtonStyle())
                        if scanner.stage == .result, let reading = scanner.reading {
                            Button(adjusting ? "Done" : "Adjust dimensions") { scanner.lockMeasurement()
                                if !adjusting {
                                    adjustmentCategory = scanner.carrier == .canadaPost
                                        ? ShippingCategory.allCases.first { ShippingLimits.withinMaximum(reading, category: $0) }
                                        : nil
                                }
                                sizeLimitMessage = nil
                                withAnimation { adjusting.toggle() } }.buttonStyle(DarkActionButtonStyle())
                            Button("Save", systemImage: "bookmark") { scanner.lockMeasurement(); complete(reading) }
                                .buttonStyle(ScanSaveButtonStyle())
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity)
                .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 22))
                }
                .padding(8)
            }
        }
        .task(id: phase) {
            guard phase == .active, AutomaticScanner.supported else { scanner.stop(); return }
            allowed = await AVCaptureDevice.requestAccess(for: .video)
            checked = true
            guard allowed, !Task.isCancelled else { return }
            while !Task.isCancelled {
                scanner.updateAim()
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        .onChange(of: scanner.carrier) { _, _ in scanner.refreshTint() }
        .onDisappear { scanner.stop() }
    }
    private func carrierRecommendation(size: Dimensions) -> some View {
        let candidates = CarrierPackaging.supplies(for: scanner.carrier, catalog: []).compactMap(\.package)
        let match = candidates.filter { FitCalculator.assess(object: size, package: $0.dimensions, padding: 0)?.fits == true }
            .min { a, b in
                a.dimensions.length * a.dimensions.width * a.dimensions.height < b.dimensions.length * b.dimensions.width * b.dimensions.height
            }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Based on size").font(.subheadline)
            Text(match?.name ?? "Your own packaging").font(.title2.bold())
            Text(match == nil ? "Check carrier limits for your packed shipment." : "Listed size match · confirm internal space and packed weight.")
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

}

private struct ResultCardHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ScanSaveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14).padding(.vertical, 10)
            .foregroundStyle(.black)
            .background(Color(red: 70 / 255, green: 203 / 255, blue: 1), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct ScanCategoryNotice: View {
    let size: Dimensions
    @State private var showingDetails = false
    private var category: ShippingCategory? {
        ShippingCategory.allCases.first { ShippingLimits.withinMaximum(size, category: $0) }
    }
    private var needsThicknessCheck: Bool { ShippingLimits.needsOversizedThicknessCheck(size) }
    private var title: String {
        if needsThicknessCheck { return "Oversized?" }
        return switch category {
        case .letter: "Lettermail"
        case .oversized: "Oversized"
        case .parcel: "Parcel"
        case nil: "Over parcel limits"
        }
    }
    var body: some View {
        HStack(spacing: 16) {
            Image(category == .letter ? "PackagingLettermail0" : (category == .oversized || needsThicknessCheck) ? "PackagingOversized0" : "PackagingParcel0")
                .resizable().scaledToFit().frame(width: 60, height: 60)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Based on size").font(.subheadline)
                Text(title).font(.title2.bold())
                if needsThicknessCheck {
                    Text("Check thickness · must fit the 2 cm slot").font(.subheadline)
                }
            }
            Spacer()
            Button { showingDetails = true } label: {
                Image(systemName: "info.circle").font(.title).padding(8)
            }.tint(.white).accessibilityLabel("Shipping category details")
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .alert(title, isPresented: $showingDetails) {
            Button("OK", role: .cancel) { }
        } message: {
            if needsThicknessCheck {
                Text("This flat-looking scan may qualify for Oversized, but the camera cannot confirm how much a bubble mailer compresses. Check that the sealed package fits the 2 cm slot, then enter its verified thickness using Adjust dimensions. Oversized requires no more than 38 × 27 × 2 cm and 500 g packed. Until corrected, pricing uses the scanned dimensions. A package that remains thicker than 2 cm needs Parcel.")
            } else {
                Text((category?.limitsLabel ?? "Exceeds Canada Post domestic parcel size limits.")
                     + "\nSize estimate only. Packed weight and contents still need checking.")
            }
        }
    }
}

private struct AutomaticCamera: UIViewRepresentable {
    let scanner: AutomaticScanner
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        scanner.start(in: view)
        let tap = UITapGestureRecognizer(target: scanner, action: #selector(AutomaticScanner.targetObject(_:)))
        let hold = UILongPressGestureRecognizer(target: scanner, action: #selector(AutomaticScanner.holdObject(_:)))
        hold.minimumPressDuration = 0.35
        tap.require(toFail: hold)
        let pan = UIPanGestureRecognizer(target: scanner, action: #selector(AutomaticScanner.moveBox(_:)))
        pan.maximumNumberOfTouches = 1
        tap.require(toFail: pan)
        hold.require(toFail: pan)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(hold)
        view.accessibilityHint = "Tap or press and hold an object to measure it."
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) {
        view.session.pause()
        view.session.delegate = nil
    }
}
#else
struct GuidedScanner: View {
    let complete: (Dimensions) -> Void
    var body: some View {
        ContentUnavailableView("LiDAR required", systemImage: "viewfinder",
            description: Text("Scan with a LiDAR-equipped iPhone or iPad, or enter dimensions in Manual."))
    }
}
#endif
