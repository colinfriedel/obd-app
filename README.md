# RSX Gauges

An iPhone app that reads a 2003 Acura RSX's engine computer through an OBDLink CX Bluetooth
adapter and shows live gauges, trouble codes, alerts, and an estimate of the gas left, including on
the CarPlay Dashboard through a Live Activity.

The RSX uses K-line OBD-II (ISO 9141-2), which manages only about 5 to 7 requests per second for
every reading combined, and it reports no fuel or airflow data. Most of the interesting work comes
from those two limits.

Spec, design, and in-car testing by me ([`RSX_OBD_APP_SPEC.md`](RSX_OBD_APP_SPEC.md)); the code
was written with Claude Code.

## What it does

- **Drive**: a glance screen with two big dials, small gauges and readouts, in two looks, one styled
  after the RSX's red instrument cluster
- **Live**: any reading the car supports, in saved layouts, with each reading's actual refresh rate
  and a polling budget meter
- **Codes**: stored and pending trouble codes with plain-English text, freeze frame, readiness
  monitors, and clearing codes behind a warning
- **Alerts**: limits for each reading, with suggested values learned from your own drives
- **Fuel**: gas left, range, live and trip MPG. Fuel burned is worked out from manifold pressure,
  RPM, intake temperature, and the air-fuel sensor, then calibrated against the gallons pumped at
  each full fill-up (logged here, or read from my Dipstick app through an App Group)
- **CarPlay Dashboard / Lock Screen**: a Live Activity with coolant, battery voltage, gas and range.
  A "Start RSX Gauges" Shortcuts action (iOS 17+) starts it in the background when the phone
  connects to CarPlay
- **Guest cars**: recognizes another car by its protocol and supported readings, since the RSX has
  no VIN over OBD-II, and keeps that car's data separate
- **Logs**: a raw log of every adapter exchange for each session, plus CSV export

Read-only by design: the only thing it ever sends to the car that changes anything is "clear
codes", and that needs a confirmation.

## Layout

- `OBDKit/`: the UI-free core: Bluetooth and mock transports, the ELM327 layer, decoders, trouble
  codes, the polling scheduler, alerts, and the fuel estimate. Includes `SimulatedRSX`, which powers
  Demo mode and the tests. `swift test` runs on the Mac.
- `DipstickDesign/`: the design system shared with Dipstick, plus the gauges and the Cluster theme.
- `RSXGauges/`: the app (Drive, Live, Codes, Alerts, More).
- `RSXGaugesWidgets/`: the Live Activity.
- `docs/FIRST_CONNECTION.md`: notes from the first runs on the real car.
- `project.yml`: XcodeGen spec. The `.xcodeproj` is generated and not committed.

## Build

```bash
brew install xcodegen
xcodegen generate
open RSXGauges.xcodeproj
```

iOS 16 or later (the Live Activity needs 16.2, and the CarPlay Dashboard needs iOS 26). Demo mode
(on until an adapter is paired) runs on a simulated RSX, so the app works in the simulator without
a car. Signing uses my team ID in `project.yml`; change it to yours to run on a device.

## Tests

```bash
swift test --package-path OBDKit
```

Includes replays of real RSX sessions from `OBDKit/Tests/OBDKitTests/Fixtures`.
