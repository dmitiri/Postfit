import SwiftUI

/// Parcel preparation advice drawn from Canada Post's packaging and wrapping guide and UPS packaging tips.
struct PackingTopic: Identifiable {
    let id: String
    let icon: String
    let summary: String
    let tips: [String]

    static let all: [PackingTopic] = [
        PackingTopic(id: "Choose the right container", icon: "shippingbox",
                     summary: "A rigid, sturdy box in good condition.",
                     tips: [
                        "Use a rigid outer container. Corrugated cardboard boxes are a good choice.",
                        "Reusing a box? Make sure it's still strong, with no tears, dents or soft corners.",
                        "Remove or cover old labels, barcodes, addresses and markings.",
                        "Avoid boxes with handles, loops or loose material that could catch in sorting equipment.",
                        "Pick a box with room for cushioning on every side. Postfit's padding setting helps size this.",
                     ]),
        PackingTopic(id: "Protect the contents", icon: "square.stack.3d.up",
                     summary: "Cushion every side and stop movement.",
                     tips: [
                        "Cushion fragile items on the top, bottom and all sides.",
                        "Wrap each item separately, and keep items with sharp edges or liquids apart.",
                        "Fill empty space so nothing shifts. Paper, bubble wrap, foam and air pillows all work.",
                        "Add rigid support, like cardboard, to items that could bend.",
                        "A well-packed parcel should survive a drop of about 1 metre onto a hard floor.",
                     ]),
        PackingTopic(id: "Seal and label", icon: "tag",
                     summary: "Strong tape and a flat, visible label.",
                     tips: [
                        "Seal every seam with reinforced packaging tape. UPS recommends taping the top and bottom in an H pattern.",
                        "Don't use string, masking tape or ordinary household tape, and don't tape separate boxes together.",
                        "Put the label on the largest side. Keep it flat, wrinkle-free and visible.",
                        "Keep barcodes off seams, edges and creases. On tubes, place the label lengthwise.",
                        "Put a copy of the delivery and return address inside the box too.",
                     ]),
        PackingTopic(id: "Check carrier requirements", icon: "checklist",
                     summary: "Measure the sealed package and confirm the limits.",
                     tips: [
                        "Carriers measure the outside of the sealed package, so measure it after packing.",
                        "Weigh the packed parcel. Size and weight limits depend on the carrier and service.",
                        "Canada Post flat-rate boxes are for domestic shipments of up to 5 kg.",
                        "Some contents, like liquids, batteries or dangerous goods, have special rules. Check with your carrier before shipping.",
                        "Unusual shapes, like tubes or unwrapped items, can have extra fees.",
                     ]),
    ]
}

struct PackingGuideView: View {
    var checkPackedBox: (() -> Void)?
    @State private var expanded: Set<String> = [PackingTopic.all[0].id]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("A few minutes of preparation keeps your item safe and avoids surprises at the counter.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(Array(PackingTopic.all.enumerated()), id: \.element.id) { index, topic in
                    DisclosureGroup(isExpanded: Binding(
                        get: { expanded.contains(topic.id) },
                        set: { open in if open { expanded.insert(topic.id) } else { expanded.remove(topic.id) } })) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(topic.tips, id: \.self) { tip in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PackagingAppearance.brand)
                                        .accessibilityHidden(true)
                                    Text(tip).fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.subheadline)
                            }
                        }
                        .padding(.top, 12)
                    } label: {
                        HStack(spacing: 14) {
                            Text("\(index + 1)")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(PackagingAppearance.brand)
                                .frame(width: 32, height: 32)
                                .background(PackagingAppearance.brand.opacity(0.15), in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(topic.id).font(.headline).foregroundStyle(.white)
                                Text(topic.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(16)
                    .background(PackagingAppearance.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }

                if let checkPackedBox {
                    Button(action: checkPackedBox) {
                        Label("Check My Packed Box", systemImage: "ruler")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    Text("Enter your sealed package's outer size and weight to compare it with Canada Post shipping categories.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Sources").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    if let url = URL(string: "https://www.canadapost-postescanada.ca/cpc/en/support/articles/abcs-of-mailing/packaging-and-wrapping-overview.page") {
                        Link("Canada Post · Packaging and wrapping", destination: url)
                    }
                    if let url = URL(string: "https://www.ups.com/ca/en/support/shipping-support/packaging-tips") {
                        Link("UPS · Packaging tips", destination: url)
                    }
                }
                .font(.footnote)
                .padding(.top, 8)
            }
            .tint(PackagingAppearance.brand)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
            .padding(.bottom, 88)
        }
        .background(PackagingAppearance.background.ignoresSafeArea())
        .toolbarBackground(PackagingAppearance.background, for: .navigationBar)
        .navigationTitle("Before You Ship")
    }
}
