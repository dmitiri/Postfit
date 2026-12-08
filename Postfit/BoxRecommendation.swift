import Foundation

/// A package a scanned item fits in, and how the item sits inside it.
struct BoxRecommendation: Identifiable, Equatable {
    enum Kind { case envelope, carrierBox, ownBox }

    let id: String
    let name: String
    let note: String
    let kind: Kind
    /// The package's listed size.
    let size: Dimensions
    /// The package's sides laid along the item: length along the item's length, width along its
    /// width and height straight up. This is how the box is drawn around the item.
    let placed: Dimensions
    /// Room left on the tightest side after padding, in centimetres.
    let spare: Double

    /// Every package the item fits in, best first: the cheapest envelope or smallest carrier box,
    /// with a box sized to the item as the last option and the answer when nothing listed fits.
    static func options(for item: Dimensions, carrier: ShippingCarrier, packages: [PackageOption],
                        padding: Double) -> [BoxRecommendation] {
        var result: [BoxRecommendation] = []

        // Envelopes hold flat items as they are, so they're checked without padding.
        if carrier == .canadaPost {
            let envelopes: [(String, String, Dimensions)] = [
                ("lettermail", "Lettermail envelope", Dimensions(length: 24.5, width: 15.6, height: 0.5)),
                ("oversized", "Oversized envelope", Dimensions(length: 38, width: 27, height: 2)),
            ]
            for (id, name, size) in envelopes {
                if let fit = place(item, padding: 0, in: size) {
                    result.append(BoxRecommendation(id: id, name: name, note: "Largest size for this rate. Use any envelope this size or smaller.",
                                                    kind: .envelope, size: size, placed: fit.placed, spare: fit.spare))
                }
            }
        }

        result += boxes(for: carrier, item: item, packages: packages, padding: padding, labelCarrier: false)
        if result.contains(where: { $0.kind == .carrierBox }) { return result }

        // Nothing from this carrier fits: the smallest box any carrier sells, named with its carrier.
        let others = ShippingCarrier.browsingOrder.filter { $0 != carrier }.flatMap {
            boxes(for: $0, item: item, packages: packages, padding: padding, labelCarrier: true)
        }
        .sorted { $0.size.volume < $1.size.volume }
        if !others.isEmpty { return result + others }

        // Larger than every listed box: describe the box to look for, rather than inventing a product.
        let own = Dimensions(length: (item.length + 2 * padding).rounded(.up),
                             width: (item.width + 2 * padding).rounded(.up),
                             height: (item.height + 2 * padding).rounded(.up))
        if own.valid {
            result.append(BoxRecommendation(id: "own-box", name: "A box at least this size",
                                            note: "Your item is larger than every box Canada Post, UPS and Purolator list, so use a sturdy box at least this size.",
                                            kind: .ownBox, size: own, placed: own,
                                            spare: place(item, padding: padding, in: own)?.spare ?? 0))
        }
        return result
    }

    /// A carrier's rigid boxes that fit, smallest first.
    private static func boxes(for carrier: ShippingCarrier, item: Dimensions, packages: [PackageOption],
                              padding: Double, labelCarrier: Bool) -> [BoxRecommendation] {
        CarrierPackaging.supplies(for: carrier, catalog: packages).compactMap { supply -> BoxRecommendation? in
            guard let package = supply.package, let fit = place(item, padding: padding, in: package.dimensions) else { return nil }
            var name = package.name
            if name.hasPrefix(carrier.rawValue + " ") { name.removeFirst(carrier.rawValue.count + 1) }
            if labelCarrier { name = carrier.rawValue + " " + name }
            let note = CarrierPackaging.isFlatRate(package.id)
                ? "Flat rate: postage included anywhere in Canada up to 5 kg."
                : supply.note
            return BoxRecommendation(id: package.id, name: name, note: note + " Listed size; box walls take a little room, so check before you pack.",
                                     kind: .carrierBox, size: package.dimensions, placed: fit.placed, spare: fit.spare)
        }
        .sorted { $0.size.volume < $1.size.volume }
    }

    /// The orientation that fits the item (plus padding) with the most room on its tightest side.
    static func place(_ item: Dimensions, padding: Double, in box: Dimensions) -> (placed: Dimensions, spare: Double)? {
        guard item.valid, box.valid else { return nil }
        // Needed space along the item's length, up and width.
        let need = [item.length, item.height, item.width].map { $0 + 2 * padding }
        let sides = box.axes
        let orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        var best: (placed: Dimensions, spare: Double, upright: Bool)?
        for order in orders {
            let assigned = order.map { sides[$0] }
            let room = zip(assigned, need).map { $0 - $1 }
            guard let spare = room.min(), spare >= -0.000001 else { continue }
            // Prefer keeping the item the way it's sitting: the box's thinnest side upright.
            let upright = assigned[1] == sides.min()
            let placed = Dimensions(length: assigned[0], width: assigned[2], height: assigned[1])
            if let current = best, (current.upright && !upright) || (current.upright == upright && current.spare >= spare) { continue }
            best = (placed, spare, upright)
        }
        return best.map { ($0.placed, $0.spare) }
    }
}
