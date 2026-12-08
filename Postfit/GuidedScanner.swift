import SwiftUI
#if os(iOS)
import ARKit
import RealityKit
import AVFoundation

struct GuidedScanner: View {
    var packages: [PackageOption] = []
    let complete: (Dimensions) -> Void
    @AppStorage("measure.defaultPadding") private var padding = 0.5
    @State private var scanner = AutomaticScanner()
    @State private var allowed = false
    @State private var checked = false
    @State private var adjusting = false
    @State private var adjustmentCategory: ShippingCategory?
    @State private var sizeLimitMessage: String?
    @State private var page = ResultPage.box
    /// The original box guide plays briefly at the start of each scan, then fades into the ring.
    @State private var showIntro = true
    @State private var introID = UUID()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            if allowed && AutomaticScanner.supported && phase == .active {
                AutomaticCamera(scanner: scanner)
                    .overlay {
                        // Redrawn every display frame from the current camera pose, so the outline
                        // stays on the item as the phone moves instead of trailing behind it.
                        if scanner.showsOutline {
                            TimelineView(.animation) { _ in
                                Canvas { context, _ in
                                    let points = scanner.outlinePolygon()
                                    guard points.count >= 3 else { return }
                                    var shape = Path()
                                    shape.addLines(points)
                                    shape.closeSubpath()
                                    context.fill(shape, with: .color(PackagingAppearance.brand.opacity(0.12)))
                                    context.stroke(shape, with: .color(PackagingAppearance.brand),
                                                   style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: scanner.showsOutline)
                    .overlay {
                        if scanner.stage != .result {
                            GeometryReader { geometry in
                                let point = scanner.targetPoint ?? CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                                ZStack {
                                    if showIntro {
                                        ScanIntro().transition(.opacity.combined(with: .scale(scale: 0.6)))
                                    } else {
                                        ScanReticle(stage: scanner.stage, progress: scanner.progress)
                                            .transition(.opacity.combined(with: .scale(scale: 1.6)))
                                    }
                                }
                                .position(point)
                                .task(id: introID) {
                                    do { try await Task.sleep(for: .seconds(2.2)) } catch { return }
                                    withAnimation(.easeInOut(duration: 0.6)) { showIntro = false }
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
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
        .overlay(alignment: .top) {
            if allowed && AutomaticScanner.supported { topBar }
        }
        .overlay(alignment: .bottom) {
            if allowed && AutomaticScanner.supported {
                bottomCard
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .animation(.snappy(duration: 0.3), value: scanner.stage)
                    .animation(.snappy(duration: 0.3), value: adjusting)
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
        .onChange(of: padding, initial: true) { _, value in scanner.padding = value; scanner.refreshTint() }
        .onChange(of: packages.map(\.id), initial: true) { _, _ in scanner.packages = packages; scanner.refreshTint() }
        .onChange(of: scanner.stage) { _, stage in if stage == .result { page = .box } }
        .onDisappear { scanner.stop() }
    }

    // MARK: Top bar

    /// Carrier and reset float at the top, clear of the item in the middle of the frame.
    private var topBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Picker("Carrier", selection: $scanner.carrier) {
                    ForEach(ShippingCarrier.browsingOrder) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(4)
                .glassEffect(.regular, in: .capsule)

                Button {
                    adjusting = false
                    scanner.reset()
                    showIntro = true
                    introID = UUID()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Scan again")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: Bottom card

    private var bottomCard: some View {
        VStack(spacing: 14) {
            if scanner.stage == .result, let reading = scanner.reading {
                if adjusting {
                    adjustControls(reading)
                } else {
                    resultPages(reading)
                }
                actions(reading)
            } else {
                statusRow
            }
        }
        .padding(16)
        .frame(maxWidth: 600)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: scanner.stage == .surface ? "viewfinder" : "cube.transparent")
                    .font(.title3)
                    .foregroundStyle(PackagingAppearance.brand)
                    .symbolEffect(.pulse, isActive: scanner.stage == .surface)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle).font(.subheadline.weight(.semibold))
                    Text(scanner.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if scanner.stage == .measuring {
                ProgressView(value: scanner.progress)
                    .tint(PackagingAppearance.brand)
                    .animation(.easeOut(duration: 0.25), value: scanner.progress)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statusTitle: String {
        switch scanner.stage {
        case .surface: "Looking for your item"
        case .object: "Item found"
        case .measuring: "Measuring"
        case .result: "Done"
        }
    }

    private func resultPages(_ reading: Dimensions) -> some View {
        VStack(spacing: 10) {
            TabView(selection: $page) {
                BoxPage(recommendation: scanner.recommendation, options: scanner.boxOptions, select: scanner.selectBox, needsThicknessCheck: scanner.carrier == .canadaPost && ShippingLimits.needsOversizedThicknessCheck(reading))
                    .tag(ResultPage.box)
                ItemPage(item: reading, padding: padding, carrier: scanner.carrier,
                         recommendation: scanner.recommendation, note: scanner.message, flat: scanner.flatItem)
                    .tag(ResultPage.item)
                TipPage(recommendation: scanner.recommendation)
                    .tag(ResultPage.tip)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 96)

            HStack(spacing: 6) {
                ForEach(ResultPage.allCases, id: \.self) { item in
                    Capsule()
                        .fill(item == page ? Color.white : Color.white.opacity(0.3))
                        .frame(width: item == page ? 16 : 6, height: 6)
                        .animation(.snappy, value: page)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func adjustControls(_ reading: Dimensions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Adjust to cover your item").font(.subheadline.weight(.semibold))
            ForEach(ShippingAxis.allCases) { axis in
                let maximum = adjustmentCategory.map {
                    ShippingLimits.sliderMaximum(axis, size: reading, category: $0)
                } ?? max(100, axis.value(in: reading))
                HStack(spacing: 12) {
                    Text(axis == .height ? "Height" : axis.rawValue)
                        .font(.caption)
                        .frame(width: 52, alignment: .leading)
                    Slider(value: Binding(
                        get: { axis.value(in: scanner.reading ?? reading) },
                        set: { value in
                            scanner.adjust(to: axis.replacing(in: scanner.reading ?? reading, with: min(maximum, value)))
                            sizeLimitMessage = value >= maximum - 0.001
                                ? adjustmentCategory.map { ShippingLimits.limitMessage(for: $0) } : nil
                        }
                    ), in: 0.1...max(0.1001, maximum))
                    .tint(PackagingAppearance.brand)
                    .accessibilityLabel(axis.rawValue)
                    Text("\(axis.value(in: reading).formatted(.number.precision(.fractionLength(1)))) cm")
                        .font(.caption.monospacedDigit())
                        .frame(width: 56, alignment: .trailing)
                }
            }
            if let sizeLimitMessage {
                Text(sizeLimitMessage).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func actions(_ reading: Dimensions) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    scanner.lockMeasurement()
                    if !adjusting {
                        adjustmentCategory = scanner.carrier == .canadaPost
                            ? ShippingCategory.allCases.first { ShippingLimits.withinMaximum(reading, category: $0) }
                            : nil
                    }
                    sizeLimitMessage = nil
                    adjusting.toggle()
                } label: {
                    Label(adjusting ? "Done" : "Adjust", systemImage: adjusting ? "checkmark" : "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)

                Button {
                    scanner.lockMeasurement()
                    complete(scanner.reading ?? reading)
                } label: {
                    Label("Save", systemImage: "bookmark.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(PackagingAppearance.brand)
            }
            .font(.body.weight(.semibold))
            .controlSize(.large)
        }
    }
}

private enum ResultPage: CaseIterable { case box, item, tip }

// MARK: - Reticle

/// The aim point: a softly wobbling ring in the brand blue around a white centre dot.
/// While measuring, dark blue fills the ring as the size settles.
private struct ScanReticle: View {
    let stage: AutomaticScanner.Stage
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let fill = Color(red: 0.12, green: 0.35, blue: 0.53)

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            // It wobbles more while searching and calms down once an item is found.
            let amount = stage == .surface ? 1.0 : 0.45
            let ring = WobblyRing(phase: time, amount: amount)
            ZStack {
                ring.stroke(PackagingAppearance.brand, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                if stage == .measuring {
                    ring.trim(from: 0, to: max(0.03, progress))
                        .stroke(Self.fill, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.25), value: progress)
                }
                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
            }
        }
        .frame(width: 68, height: 68)
        .shadow(color: .black.opacity(0.35), radius: 4)
    }
}

/// A circle whose radius ripples with two slow waves running in opposite directions,
/// so the edge moves organically without ever repeating exactly.
private struct WobblyRing: Shape {
    var phase: Double
    var amount: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - 4
        var path = Path()
        let steps = 96
        for step in 0...steps {
            let angle = Double(step) / Double(steps) * 2 * .pi
            let wobble = (sin(angle * 5 + phase * 2.2) * 1.6 + sin(angle * 3 - phase * 1.5) * 1.2) * amount
            let r = radius + wobble
            let point = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }
}

/// The original box-outline guide, shown briefly at the aim point before it hands over to the ring.
private struct ScanIntro: View {
    var body: some View {
        ScanBoundsAnimation()
            .frame(width: 200, height: 150)
            .clipped()
    }
}

// MARK: - Result pages

private struct BoxPage: View {
    let recommendation: BoxRecommendation?
    let options: [BoxRecommendation]
    let select: (String) -> Void
    let needsThicknessCheck: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: recommendation?.kind == .envelope ? "envelope.fill" : "shippingbox.fill")
                .font(.title2)
                .foregroundStyle(PackagingAppearance.brand)
                .frame(width: 52, height: 52)
                .background(PackagingAppearance.brand.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(needsThicknessCheck ? "Check packed thickness" : recommendation?.kind == .ownBox ? "No listed box fits" : "Fits in")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(needsThicknessCheck ? "Oversized?" : recommendation?.name ?? "—")
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let recommendation {
                    Text(needsThicknessCheck ? "Must fit the 2 cm slot · up to 500 g" : recommendation.size.label)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if options.count > 1 {
                Menu {
                    ForEach(options) { option in
                        Button {
                            select(option.id)
                        } label: {
                            if option.id == recommendation?.id {
                                Label("\(option.name) · \(option.size.label)", systemImage: "checkmark")
                            } else {
                                Text("\(option.name) · \(option.size.label)")
                            }
                        }
                    }
                } label: {
                    Text("Change")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.glass)
                .tint(PackagingAppearance.brand)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct ItemPage: View {
    let item: Dimensions
    let padding: Double
    let carrier: ShippingCarrier
    let recommendation: BoxRecommendation?
    let note: String
    let flat: Bool

    private var category: String {
        if carrier == .canadaPost && ShippingLimits.needsOversizedThicknessCheck(item) {
            return "Oversized? Verify packed thickness"
        }
        guard let recommendation else { return "" }
        if recommendation.kind == .envelope { return "Ships as " + recommendation.name.replacingOccurrences(of: " envelope", with: "") }
        guard carrier == .canadaPost else { return "Ships with " + carrier.rawValue }
        return ShippingLimits.withinMaximum(recommendation.size, category: .parcel) ? "Ships as Parcel" : "Over parcel limits"
    }

    private var paddingLabel: String {
        recommendation?.kind == .envelope ? "No padding"
            : padding.formatted(.number.precision(.fractionLength(0...1))) + " cm padding"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Your item").font(.caption).foregroundStyle(.secondary)
            Text(item.label)
                .font(.title3.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("\(paddingLabel) · \(category)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if flat || ShippingLimits.needsOversizedThicknessCheck(item) {
                Label("Check sealed thickness · Oversized max 2 cm", systemImage: "ruler")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            } else if note.hasPrefix("Best estimate") {
                Label("Best estimate · check the box covers your item", systemImage: "exclamationmark.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct TipPage: View {
    let recommendation: BoxRecommendation?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "hand.raised.fill")
                .font(.title2)
                .foregroundStyle(PackagingAppearance.brand)
                .frame(width: 52, height: 52)
                .background(PackagingAppearance.brand.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Before you pack").font(.headline)
                Text(recommendation?.note ?? "Wrap your item and fill empty space so it can't move.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct AutomaticCamera: UIViewRepresentable {
    let scanner: AutomaticScanner
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RealityKit draws a grounding shadow on the detected surface, over the camera image. It covers
        // real items sitting there and flickers as the surface estimate updates, so keep it off.
        view.renderOptions.insert(.disableGroundingShadows)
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
