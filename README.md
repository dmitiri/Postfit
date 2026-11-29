# Postfit Alpha

An iPhone packaging companion: compare an object's dimensions with packaging and preview a life-size package through the camera.

## Starting architecture

- SwiftUI application with ARKit and RealityKit for surface detection and a translucent, true-scale box outline. Use metres in AR and centimetres in the interface.
- Firebase Hosting serves a versioned JSON packaging catalog over HTTPS. Native URLSession can fetch this public data without a Firebase SDK or user account.
- Bundle a fallback catalog; validate remote data before replacing it. Preserve the last valid catalog and display its date and offline state.
- Process camera frames on the device. The initial alpha does not require camera uploads, accounts, analytics, or a database.
- Brand source: Brand/postfit.svg, supplied by the user. Dark charcoal, off-white lettering, cyan #46CBFF accents.

## First usable milestone

1. Enter object length, width, height, and protective padding per side in cm; optionally enter packed weight.
2. Compare all six orthogonal orientations against verified internal package dimensions. Reject nonfinite, zero, and negative measurements. Add twice the padding to each object axis.
3. Show estimated fit, best orientation, clearance per axis, and unused bounding-box volume. Volume alone cannot establish fit. Label volume as an estimate for irregular objects; do not call it measured empty space.
4. Select a package and tap a detected horizontal surface to place a transparent box at its real scale. Provide reset, tracking guidance, permission-denied guidance, and a non-AR dimensions view for unsupported devices.
5. Display source and verification status for each packaging option. Published dimensions with an unknown internal/external basis permit an approximate preview only, not a confirmed fit result.

## Subsequent milestones

- Guided point-to-point measurement with manual correction; test accuracy on physical devices and varied surfaces before claiming automatic scanning.
- UPS Canada packaging after verifying regional availability, usable internal dimensions, and service restrictions from official sources.
- Bubble mailers: model seam allowance, usable opening, thickness and closure limits. Flat envelope dimensions do not define a rigid cuboid cavity. Develop a flexible 3D envelope preview separately and avoid guaranteed-fit results until physically validated.
- TestFlight testing, accessibility, icon assets, privacy disclosures, screenshots, support/privacy URLs, and App Store submission.

## Firebase workflow

Firebase project: `postfit-alpha-0599` (Postfit Alpha). Hosting configuration and the default project alias live in backend/.

To publish catalog changes, run from backend/:

```sh
npx -y firebase-tools@latest deploy --only hosting --project postfit-alpha-0599
```

The catalog will be available at https://postfit-alpha-0599.web.app/v1/packages.json for the project's default Hosting site. Confirm the actual Hosting URL after deployment. Once a default project is configured, `firebase deploy` publishes the configured Hosting content. Catalog edits can then reach the app when it refreshes.

Native screen, AR, and executable behavior changes require a new Xcode build and distribution through TestFlight/App Store. Firebase deployment does not replace the installed iOS binary.

## Required next setup

The Xcode project is Postfit.xcodeproj in this directory. Native UI and AR implementation are still pending. Choose your signing team and final bundle identifier before iOS Firebase app registration if native Firebase SDK services are added. The public Hosting catalog uses HTTPS and does not require an iOS SDK registration.

## Sources

- Firebase Hosting: https://firebase.google.com/docs/hosting/quickstart
- Apple distribution rules: https://developer.apple.com/app-store/review/guidelines/ (2.5.2)
- Canada Post catalog source: https://www.canadapost-postescanada.ca/cpc/en/personal/stamps-and-packaging/flat-rate-box.page

Catalog source checked October 20, 2026. Canada Post lists published dimensions but does not identify their internal/external basis on this page; internal dimensions remain unverified. This foundation is not yet a runnable or App Store-ready app.

## Implemented alpha — October 21, 2026

The native app now provides manual dimensions, padding, six-orientation comparisons, clearance and unused bounding volume estimates, Firebase catalog refresh with bundled/cached fallback, and a surface-anchored wireframe AR box preview. Published-dimension estimates are explicitly not confirmed internal fits. No automatic object measurement, UPS catalog or flexible mailer model is implemented yet.

Validation: iOS Simulator Debug build succeeded; eight executable fit/catalog checks passed. Run them with `swiftc Postfit/Packaging.swift Tests/main.swift -o /tmp/postfit-tests && /tmp/postfit-tests`. Physical-device camera permissions, surface detection, tracking stability and real-world scale still require testing on an iPhone. The project currently targets iOS 27; the phone must satisfy that deployment target.

Open Postfit.xcodeproj, select your connected iPhone and Run. Tap Preview in AR, grant camera access, slowly scan a textured table in good light, and tap the detected surface. Use Reset placement to restart tracking. Verify scale against a ruler and a real package before relying on results.

## Scanner-first navigation

The home screen follows the supplied navy/cyan design with Scan / Manual and Saved / Measure / Packaging navigation. Saved measurements use an atomic JSON file in Application Support, including a name, dimensions, padding, and date. They can be restored into Manual and deleted with confirmation. Packaging supports search and comparisons against the active measurement.

Scan is guided six-point AR measurement using detected surfaces, not automatic object recognition. Verify endpoints and dimensions manually, especially height; unsupported devices and denied permissions retain Manual access. Camera sessions pause when leaving Scan. Physical-device measurement accuracy remains unverified.

Persistence checks: `swiftc Postfit/Packaging.swift Postfit/SavedMeasurements.swift Tests/SavedMeasurementsTests.swift -o /tmp/postfit-saved-tests && /tmp/postfit-saved-tests`.
