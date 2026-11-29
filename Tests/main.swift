import Foundation
func check(_ condition: Bool, _ name: String) { precondition(condition, name); print("PASS: \(name)") }
let box = Dimensions(length: 30, width: 20, height: 10)
let rotated = FitCalculator.assess(object: Dimensions(length: 9, width: 29, height: 19), package: box, padding: 0)!
check(rotated.fits, "Rotation permits fit")
check(abs(rotated.unusedVolume - 1041) < 0.001, "Unused volume")
check(!FitCalculator.assess(object: Dimensions(length: 29, width: 19, height: 9), package: box, padding: 1)!.fits, "Padding prevents fit")
check(!FitCalculator.assess(object: Dimensions(length: 31, width: 1, height: 1), package: box, padding: 0)!.fits, "Small volume does not imply fit")
check(FitCalculator.assess(object: Dimensions(length: .nan, width: 1, height: 1), package: box, padding: 0) == nil, "Invalid measurement rejected")
check(FitCalculator.assess(object: box, package: box, padding: -1) == nil, "Negative padding rejected")
check(FitCalculator.assess(object: box, package: box, padding: 0)!.unusedVolume == 0, "Exact fit")
let data = try Data(contentsOf: URL(fileURLWithPath: "backend/public/v1/packages.json"))
let catalog = try JSONDecoder().decode(Catalog.self, from: data)
try catalog.validate()
check(catalog.packages.count == 4 && catalog.packages.allSatisfy { !$0.verified }, "Unverified catalog stays approximate")
