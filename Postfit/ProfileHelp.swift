import SwiftUI

/// In-app help, written against Postfit's actual measuring, packaging and estimate features.
struct HelpArticle: Identifiable, Hashable {
    struct Block: Hashable {
        var heading: String?
        var text: String
    }

    let id: String
    let title: String
    let icon: String
    let summary: String
    let blocks: [Block]
}

private struct HelpGroup: Identifiable {
    let id: String
    let articles: [HelpArticle]
}

private enum HelpLibrary {
    static let groups: [HelpGroup] = [
        HelpGroup(id: "Getting started", articles: [
            HelpArticle(
                id: "how-it-works", title: "How Postfit works", icon: "sparkles",
                summary: "From item to packaging, estimate and preview.",
                blocks: [
                    .init(text: "Postfit helps you get an item ready to ship in four steps."),
                    .init(heading: "1. Measure", text: "Open Measure in the tab bar and choose a method: an automatic scan, Box Scan, Points or Manual entry. Measurements are in centimetres."),
                    .init(heading: "2. Find packaging", text: "Packaging compares your item, plus any protective padding, with Canada Post categories and flat-rate boxes, and with published UPS and Purolator supplies."),
                    .init(heading: "3. Estimate shipping", text: "Shipping location & cost gives published Canada Post retail postage where it applies. For other services it links to the carrier's rate calculator so you can enter the quote you receive."),
                    .init(heading: "4. Preview in AR", text: "See a life-size box in your space before you buy or pack it. Save a measurement to reuse it any time from the Saved tab."),
                ]),
            HelpArticle(
                id: "methods", title: "Choosing a measuring method", icon: "ruler",
                summary: "Auto, Box Scan, Points and Manual.",
                blocks: [
                    .init(heading: "Auto · all shapes", text: "Centre your item in the camera and Postfit outlines it and estimates its size. Works for most shapes. Requires an iPhone with LiDAR."),
                    .init(heading: "Box Scan", text: "Made for rectangular items and boxes. Tap the corners of the top face, capture it, then set the height. Requires an iPhone with LiDAR."),
                    .init(heading: "Points", text: "Aim the centre dot at one end of an edge, place a point, then place another at the other end. Repeat for each side. Useful for items a scan can't outline cleanly."),
                    .init(heading: "Manual", text: "Type the length, width and height in centimetres, plus padding per side. Use this when you already know the size or want to correct a scan. Switch to My packed box to check a sealed package and its weight against shipping categories."),
                ]),
            HelpArticle(
                id: "ar", title: "Previewing packages in AR", icon: "arkit",
                summary: "See a life-size box before you pack.",
                blocks: [
                    .init(text: "Home shows the camera with a life-size package placed in your space."),
                    .init(heading: "Placing the box", text: "Point your camera at the floor or a table until the box appears. Move slowly so your iPhone can find the surface."),
                    .init(heading: "Switching carriers", text: "Swipe the panels at the bottom to move between Canada Post, UPS and Purolator. Each panel lets you choose packaging or adjust dimensions."),
                    .init(heading: "Saved items", text: "In Saved, tap Use measurement to preview that item's size. It opens on your preferred carrier, which you can change in Account."),
                    .init(heading: "If nothing appears", text: "AR needs camera access and a compatible iPhone. Check Camera access in Account."),
                ]),
        ]),
        HelpGroup(id: "Measuring", articles: [
            HelpArticle(
                id: "accuracy", title: "Measuring accurately", icon: "scope",
                summary: "Tips for reliable scans and points.",
                blocks: [
                    .init(heading: "Set the scene", text: "Use good, even light. Place the item on a flat surface with some space around it, ideally one that contrasts with the item."),
                    .init(heading: "Keep it in view", text: "Keep the whole item in the frame and hold your iPhone steady. For Points, move closer so the centre dot lands exactly on each edge."),
                    .init(heading: "Measure the widest points", text: "Include handles, spouts, lids and anything that sticks out. The box has to fit the item's largest outline."),
                    .init(heading: "Check near a limit", text: "Camera measurements are estimates. If an item is close to a packaging or category limit, confirm each side with a ruler and correct it in Manual."),
                ]),
            HelpArticle(
                id: "dimensions", title: "Length, width and height", icon: "cube",
                summary: "What each dimension means.",
                blocks: [
                    .init(heading: "Length", text: "Usually the longest side of the item."),
                    .init(heading: "Width", text: "The next-longest side, measured across."),
                    .init(heading: "Height", text: "How tall the item stands, or its thickness for flat items like envelopes."),
                    .init(heading: "Orientation doesn't matter", text: "When checking fit, Postfit tries every way of turning your item in the box, so you don't need to enter the sides in a particular order."),
                ]),
            HelpArticle(
                id: "padding", title: "Protective padding", icon: "square.stack.3d.up",
                summary: "Room for bubble wrap and fill.",
                blocks: [
                    .init(text: "Padding is the cushioning space you want between your item and every wall of the box."),
                    .init(heading: "How it's applied", text: "Padding is added to both ends of each side. With 1 cm of padding, a 20 × 10 × 5 cm item needs a box of at least 22 × 12 × 7 cm."),
                    .init(heading: "Choosing an amount", text: "Fragile items need more cushioning than sturdy ones. Base the amount on the packing material you plan to use. Manual entry accepts 0 to 100 cm per side."),
                    .init(heading: "Your default", text: "Set Default padding in Account to have it filled in when you enter dimensions manually."),
                ]),
            HelpArticle(
                id: "no-fit", title: "When an item doesn't fit", icon: "arrow.up.left.and.arrow.down.right",
                summary: "What to try next.",
                blocks: [
                    .init(heading: "Re-measure", text: "Confirm the size with a ruler. A scan that's slightly high can push an item past a limit."),
                    .init(heading: "Review padding", text: "If the item is sturdy, less padding may be enough."),
                    .init(heading: "Try other packaging", text: "Look at a larger flat-rate box, another carrier's supplies, or the Parcel category, which allows much larger packages."),
                    .init(heading: "Check your own box", text: "Using your own box? Choose My packed box in Manual and enter its outer size and weight to see which shipping categories it falls into."),
                ]),
        ]),
        HelpGroup(id: "Shipping", articles: [
            HelpArticle(
                id: "categories", title: "Carrier packaging categories", icon: "shippingbox",
                summary: "Lettermail, Oversized, Parcel and supplies.",
                blocks: [
                    .init(heading: "Canada Post Lettermail", text: "Standard Lettermail is for items up to 24.5 × 15.6 × 0.5 cm and 50 g. Oversize Lettermail is for items up to 38 × 27 × 2 cm and 500 g."),
                    .init(heading: "Canada Post Parcel", text: "Domestic parcels can have a longest side of up to 200 cm and a length plus girth of up to 300 cm, at up to 30 kg."),
                    .init(heading: "Flat-rate boxes", text: "Canada Post flat-rate boxes come in Extra small, Small, Medium and Large. They're for domestic shipments of up to 5 kg."),
                    .init(heading: "UPS and Purolator", text: "Postfit lists published packaging supplies and their sizes. \"Within listed dimensions\" means your item fits the published size. Inner space can be smaller, so confirm before you pack."),
                ]),
            HelpArticle(
                id: "estimates", title: "Understanding shipping estimates", icon: "dollarsign.circle",
                summary: "Where the numbers come from.",
                blocks: [
                    .init(heading: "Published postage", text: "For Canada Post Lettermail, Oversized and flat-rate boxes, Postfit shows published retail postage in CAD, before tax, once you enter a packed weight."),
                    .init(heading: "Route-based prices", text: "Canada Post parcels, UPS and Purolator prices depend on the route, size, weight and service. Postfit links to each carrier's rate calculator, and you can enter the quote you get to keep it with your estimate."),
                    .init(heading: "Your addresses", text: "Your ship-from and ship-to addresses in Account fill in the origin postal code, destination country and destination postal code."),
                    .init(heading: "International", text: "Letter mail to other countries is for eligible documents only. Goods need a parcel service and a customs declaration."),
                ]),
            HelpArticle(
                id: "quotes", title: "Estimates vs. carrier quotes", icon: "checkmark.seal",
                summary: "Why the final price can differ.",
                blocks: [
                    .init(text: "A Postfit estimate helps you plan, but it isn't a guaranteed price."),
                    .init(heading: "The carrier sets the price", text: "The price you pay is set by the carrier at checkout or drop-off. It depends on the measured size and weight, the service and the options you choose."),
                    .init(heading: "Taxes and extra charges", text: "Estimates are before tax. For international shipments, the recipient may be billed separately for duties, taxes, brokerage or processing fees. Confirm who pays before promising a buyer a total."),
                    .init(heading: "Get a quote", text: "For a firm price, use the carrier's calculator or ask at the counter. Then enter that quote in Postfit if you want to keep it with your estimate."),
                ]),
        ]),
    ]
}

struct HelpCenterView: View {
    var body: some View {
        List {
            ForEach(HelpLibrary.groups) { group in
                Section(group.id) {
                    ForEach(group.articles) { article in
                        NavigationLink {
                            HelpArticleView(article: article)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: article.icon)
                                    .foregroundStyle(ProfileStyle.brand)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(article.title)
                                    Text(article.summary).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(ProfileStyle.card)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .profileTabBarClearance()
        .background(ProfileStyle.navy)
        .navigationTitle("Help & Guides")
    }
}

private struct HelpArticleView: View {
    let article: HelpArticle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: article.icon)
                        .font(.title2)
                        .foregroundStyle(ProfileStyle.brand)
                    Text(article.title).font(.title2.bold())
                    Text(article.summary).foregroundStyle(.secondary)
                }
                ForEach(article.blocks, id: \.self) { block in
                    VStack(alignment: .leading, spacing: 6) {
                        if let heading = block.heading {
                            Text(heading).font(.headline).accessibilityAddTraits(.isHeader)
                        }
                        Text(block.text)
                            .foregroundStyle(block.heading == nil ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(ProfileStyle.pagePadding)
        }
        .background(ProfileStyle.navy)
        .profileTabBarClearance()
        .navigationBarTitleDisplayMode(.inline)
    }
}
