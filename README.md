# RSX Gauges

Gauge display and diagnostics for a 2003 Acura RSX over an OBDLink CX (K-line). iOS 16+.
See `RSX_OBD_APP_SPEC.md` for the product and design spec.

## Layout

- `OBDKit/`: UI-free core (transports, ELM327 layer, decoders, codes, polling). `swift test` runs on the Mac.
- `DipstickDesign/`: Dipstick's design system plus the new gauges and the Cluster theme. Tests run on an iOS simulator.
- `RSXGauges/`: the app (Drive, Live, Codes, Alerts, More).
- `project.yml`: XcodeGen spec. The `.xcodeproj` is generated and not committed.

## Build

```bash
brew install xcodegen
xcodegen generate
open RSXGauges.xcodeproj
```

Demo mode (Settings › Adapter) runs on a simulated RSX and is on by default until Bluetooth arrives in phase 4.
