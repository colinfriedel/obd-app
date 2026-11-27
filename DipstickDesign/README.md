# DipstickDesign

Dipstick's design system, shared with the RSX gauge app: `Theme` tokens, components
(`MonoNumber`, `ReadoutTile`, `PanelList`, `StatusLine`, `ChipButton`, `OdometerView`, …),
`MPGGauge`, form fields and the bundled fonts. iOS 16+.

Copied from `Dipstick/Dipstick/Design`, with these changes:

- Everything used outside the package is `public`, with explicit public initializers.
- Dipstick-only types were replaced: `StatusLine` takes a `StatusTone` (ok / caution / alert)
  instead of `MaintenanceDueCalculator.Status`; `FormHeader` takes a color hex instead of a
  `Vehicle`; the `Vehicle.chip` extension was dropped; `OdometerField` parses digits itself.
- `CountPill` takes the noun for its VoiceOver label ("2 alerts active").
- One iOS 17 API (`Text.foregroundStyle` in `NumberTileField`) became `foregroundColor`.
- `SwipeBack.swift` was not copied: it overrides `viewDidLoad` on every
  `UINavigationController` in the process, which a library shouldn't do silently.
  Add it to the app target if the app hides the navigation bar.

- `Color(light:dark:)` is now `nonisolated` with a `@Sendable` provider. SwiftUI resolves colors
  on a background render thread; under Swift 6 the main-actor version trapped (it crashed the
  gauge app when a sheet animated). Dipstick builds in Swift 5 mode, which skips that check, so
  it hasn't hit it, but it's worth carrying this fix back to Dipstick before it moves to Swift 6.

Added for the gauge app (`Gauges/`): `ArcGauge` (generalized `MPGGauge`), `GaugeZones`,
`LiveReadoutTile`, `DualReadoutTile`, `SparklineTile`, and the Cluster theme (`ClusterTheme`,
`ClusterDial`, `ClusterMiniGauge`, `ClusterReadout`, `clusterGlow`).

Call `DipstickFonts.register()` once at launch; `UIAppFonts` can't see fonts in a package.

`swift test` doesn't apply (iOS only). Run tests on a simulator; set
`TEST_RUNNER_GALLERY_DIR` to get light/dark renders of every component (see `Gallery/`):

    xcodebuild test -scheme DipstickDesign -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
