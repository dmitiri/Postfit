import SwiftUI

extension PackageOption {
    static func preview(name: String, carrier: ShippingCarrier, dimensions: Dimensions) -> PackageOption {
        PackageOption(id: UUID().uuidString, carrier: carrier.rawValue, name: name,
                      publishedDimensionsCm: dimensions, internalDimensionsCm: nil,
                      maxPackedWeightKg: nil, fitAssessmentEnabled: false,
                      sourceURL: "", checkedOn: "")
    }
}

struct SupplyPreviewButton: View {
    let supply: CarrierSupply
    let carrier: ShippingCarrier
    let preview: (PackageOption) -> Void
    var body: some View {
        NavigationLink("Dimensions & camera") {
            SupplyCameraDetails(supply: supply, carrier: carrier)
                .padding().background(PackagingAppearance.background)
                .navigationTitle(supply.name)
        }
    }
}

struct SupplyCameraDetails: View {
    let supply: CarrierSupply
    let carrier: ShippingCarrier
    @State private var length = ""
    @State private var width = ""
    @State private var height = ""
    @State private var allowed = false
    @State private var message = "Tap a table or floor to place the box."
    @State private var request = UUID()
    private var dimensions: Dimensions? {
        let values = [length, width, height].compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard values.count == 3 else { return nil }
        let size = Dimensions(length: values[0], width: values[1], height: values[2])
        return size.valid ? size : nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            #if os(iOS)
            if allowed {
                SupplyCameraWindow(dimensions: dimensions, message: $message, request: request, carrier: carrier)
                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 24))
            } else { Text("Camera access is required for the preview.") }
            #endif
            if let dimensions { Text(dimensions.label).font(.headline.monospacedDigit()) }
            else { Text("Enter the packed dimensions to show the size guide.").font(.caption) }
            if supply.package == nil {
                HStack {
                    TextField("Length cm", text: $length)
                    TextField("Width cm", text: $width)
                    TextField("Thickness cm", text: $height)
                }
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                Text("Rectangular size guide; flexible packaging and tubes have different shapes.").font(.caption)
            }
            if !message.isEmpty { Text(message).font(.caption) }
            Button("Reset placement", systemImage: "arrow.counterclockwise") { request = UUID() }
                .buttonStyle(DarkActionButtonStyle())
        }
        .task {
            if let size = supply.package?.dimensions {
                length = String(size.length); width = String(size.width); height = String(size.height)
            } else {
                let sizes: [String: [String]] = ["ups-letter": ["32", "24"], "ups-legal": ["38", "24"],
                    "ups-pak": ["41", "30"], "ups-pad-pak": ["37", "30.5"], "ups-hard-pak": ["31", "28"],
                    "ups-tube": ["97", "15", "15"]]
                if let axes = sizes[supply.id] {
                    length = axes[0]; width = axes[1]; height = axes.count == 3 ? axes[2] : ""
                }
            }
            #if os(iOS)
            allowed = await AVCaptureDevice.requestAccess(for: .video)
            #endif
        }
    }
}
#if os(iOS)
import AVFoundation
import ARKit
import RealityKit

private struct SupplyCameraWindow: View {
    let dimensions: Dimensions?
    @Binding var message: String
    let request: UUID
    let carrier: ShippingCarrier
    var body: some View {
        if let dimensions {
            BoxARView(dimensions: dimensions, message: $message, placementRequest: request, carrier: carrier)
        } else {
            EmptySupplyCamera()
        }
    }
}
private struct EmptySupplyCamera: UIViewRepresentable {
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // RealityKit draws a grounding shadow on the detected surface, over the camera image. It covers
        // real items sitting there and flickers as the surface estimate updates, so keep it off.
        view.renderOptions.insert(.disableGroundingShadows)
        if ARWorldTrackingConfiguration.isSupported { view.session.run(SurfaceTracking.configuration()) }
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}
#endif
