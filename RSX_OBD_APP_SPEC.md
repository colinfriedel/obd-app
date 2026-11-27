# RSX OBD App — Product + Design Spec (v0.2)

Owner: Colin. Car: 2003 Acura RSX (K-line OBD-II, pre-CAN). Adapter: OBDLink CX (BLE, STN chip).
Devices: iPhone 17 Pro (daily use) and a spare iPhone 8 (iOS 16 max) kept in the glovebox as a gauge display on long trips. A computer version may come later.

Hand this whole file to Claude Code. Sections 1-4 say what to build, section 5 says how it should look, sections 6-8 cover architecture, Dipstick integration and build order.

---

## 1. Goals
1. A customizable gauge display I can glance at while driving.
2. A diagnostics area for when I'm parked: read codes, understand them, clear them (with a warning).
3. Alerts when something goes out of range.
4. Hooks into my existing app Dipstick (maintenance, mileage, trips) instead of duplicating it.

Read-only by design: the app never writes anything to the car except "clear codes", and that needs an explicit confirmation.

## 2. Hard constraints
- Target iOS 16 (the iPhone 8). Native SwiftUI + CoreBluetooth. No servers; all data stays on device.
- Dipstick requires iOS 17, so this is a SEPARATE app. Shared code goes in a local Swift package (section 6).
- K-line is slow. Expect roughly 6-8 requests per second TOTAL, shared by every gauge. No more than about 6 live items per screen, with prioritized polling.
- Battery voltage comes from the adapter (`ATRV`), not the car's computer, so it costs no K-line bandwidth. Verify on first connection.
- Supported PIDs are unknown until connected. Discover them (0100/0120/0140) and only offer gauges the car answers. Never invent or fake data on a real connection.
- The odometer is NOT a standard PID. Mileage is entered manually (or pulled from Dipstick); trip distance can be integrated from speed.
- Honda-specific ABS/SRS reading is out of scope for v1. The Reference screen covers the manual blink-code method.
- Only one device can hold the BLE connection to the adapter at a time.

## 3. Screens

Navigation: bottom tab bar with 5 tabs: **Drive, Live, Codes, Alerts, More** (More holds Reference, Settings, Log export, Dipstick link). On the iPhone 8 the app launches straight into Drive and hides the tab bar after 10 s of driving; tap anywhere to bring it back.

### 3.1 Drive (glance screen, default)
Purpose: readable at arm's length in a moving car. Screen kept awake, dimmable, landscape and portrait both supported.

Portrait layout, top to bottom:
1. **Status strip** (StatusLine style): connection state dot + text ("CONNECTED · ISO 14230"), battery-of-phone not shown. Active alert replaces it with a red banner.
2. **Two needle gauges side by side**: Coolant temperature (left), Battery voltage (right). Each is a 270° tick-mark arc gauge, ~160 pt diameter, value in big mono numerals in the center, small-caps label under it.
3. **2 x 2 grid of ReadoutTiles** (92 pt tall): Fuel trim (STFT / LTFT, two numbers in one tile), O2 upstream, Intake air temp, Throttle (tap toggles Engine load).
4. Footer row: trip max coolant, trip max RPM-free (no RPM unless added in Live), link to edit layout.

Landscape (iPhone 8 in a cradle, if used): gauges left, tiles right in a 2 x 3 grid.
Tap a gauge or tile: sheet with trip min/max/average and a 60 s sparkline.

### 3.2 Live (customizable)
Grid of any supported PIDs. Add, remove, reorder (drag). Per item choose: Tile, Arc gauge, or Sparkline tile. Choose units. Multiple saved layouts ("Trip", "Warm-up", "Diagnostics") switched with a chip row. Shows the actual refresh rate per item and a polling-budget meter ("5 of ~7 requests/sec"); warn before the budget is exceeded.

### 3.3 Codes
- Buttons: **Read codes** (BigActionButton), then lists in PanelList sections: Stored, Pending, Freeze frame, Readiness monitors.
- Each code row: code (mono, accent), plain-English meaning, expandable "Likely causes" and a free-text note.
- Check-engine lamp state shown as a StatusLine.
- **Clear codes**: confirmation sheet explaining that it also resets readiness monitors, so the car may not pass smog until it re-learns (drive cycle). Destructive button style, red.
- Offer "Log this to Dipstick" on each code (section 7).

### 3.4 Alerts
Per-item high/low thresholds with on-screen banner, optional haptic/sound. History list of triggered alerts. Alert banner uses red with an icon and text (never color alone). Every alert needs a minimum duration (e.g. 10-30 s) before firing, so idle dips and sensor blips don't cry wolf, and is suppressed when RPM is 0 (battery) or data is stale.

Ships with NO active thresholds except "data stale" and "adapter disconnected". Colin turns on the rest using the starting values below and the Threshold Helper.

**Threshold Helper (build this):** during the first several drives the app records steady-state min/typical/max for each item once the engine is warm, then shows "Your RSX normally runs X to Y" next to each threshold field and offers suggested amber/red values (amber = a bit above/below your normal band, red = well outside it). Colin accepts or edits. This is how coolant gets set, since the manual has no single "too hot" number I could find.

**Starting values (suggestions, with confidence):**
| Item | Amber | Red | Basis |
|---|---|---|---|
| Battery, engine running | below 13.5 V or above 14.8 V | below 12.8 V or above 15.1 V | Service manual charging test: 13.9-15.1 V at 2,000 rpm, high beams on (high confidence for that range). Amber/low values are my suggestion; idle with loads can read lower. |
| Battery, ignition on, engine off | below 12.2 V | below 11.8 V | General lead-acid rule of thumb (medium confidence); informational only. |
| Coolant | normal peak + ~10 °F | normal peak + ~20 °F, or still rising after the fan has run | Manual treats 176 °F (80 °C) as warmed up and the radiator fan coming on as normal operating temperature, but I found no thermostat or fan-switch temperature in the project docs. Set from your own logged "normal" (use the Helper). |
| Long-term fuel trim | beyond ±10 % sustained | beyond ±20 % sustained | Common rule of thumb; Honda sets codes at larger swings (medium confidence). |
| Short-term fuel trim | no alert | no alert | It swings constantly; display only. |
| O2, MAF, load, throttle, IAT, timing | no alert | no alert | Informational. Optional "stuck O2" check later. |

### 3.5 Reference (static, offline)
- SRS and ABS blink-code procedure via the SCS connector (service manual pp. 23-20/21 SRS, 19-33/34 ABS): ground and SCS pins, ignition ON, brake not pressed. Warning to read the manual first.
- Where the diagnostic connector is (under the dash by the accelerator pedal).
- Glossary of the live-data items (what each reading means, what is normal-ish, what is worrying).

### 3.6 Settings
Units (mph, °F, psi), adapter pairing, brightness/keep-awake, theme (dark default, light supported), raw log export, layout export/import, demo mode (MockTransport).

## 4. Live data: what to show and how to read it

Tiers (what earns screen space while driving):
- **Tier 1, always on Drive:** coolant temp, battery voltage, fuel trims, O2 upstream.
- **Tier 2, glance tiles:** intake air temp, throttle, engine load, speed, RPM (RPM and speed are already on the real cluster, so default them OFF on Drive).
- **Tier 3, Live/diagnostic only:** MAP, MAF, timing advance, fuel system status, readiness, O2 downstream.

Decoders (SAE J1979 Mode 01; A and B are the first and second data bytes):

| PID | Name | Formula | Unit |
|---|---|---|---|
| 04 | Calculated load | A * 100 / 255 | % |
| 05 | Coolant temp | A - 40 | °C |
| 06 / 07 | STFT / LTFT bank 1 | (A - 128) * 100 / 128 | % |
| 0B | Intake MAP | A | kPa |
| 0C | RPM | (256A + B) / 4 | rpm |
| 0D | Speed | A | km/h |
| 0E | Timing advance | A / 2 - 64 | ° |
| 0F | Intake air temp | A - 40 | °C |
| 10 | MAF | (256A + B) / 100 | g/s |
| 11 | Throttle position | A * 100 / 255 | % |
| 14 | O2 sensor B1S1 | A / 200 (volts); B is trim, 0xFF = unused | V |
| 03 | Fuel system status | bitfield (open/closed loop) | text |

Reading notes for the UI copy:
- Fuel trim positive = the computer is ADDING fuel (reading lean); negative = removing fuel. Long-term trim drifting far from 0 is the thing worth noticing. Do not show a scary color until Colin sets thresholds.
- Narrowband O2 swings roughly 0.1-0.9 V when in closed loop. If the RSX turns out to use a wide-range air-fuel sensor on PID 14/24, the decoder differs: DISCOVER on first connection and log the raw responses before deciding.
- Coolant: thermostat-regulated, so a steady mid-range reading is normal; the thing to watch is it climbing.

Confidence: PID formulas are standard J1979 (high confidence). Which PIDs the RSX actually answers and how it reports the O2 sensor are unverified until first connection.

---

## 5. Design system (match Dipstick)

The app looks like Dipstick, which is already modeled on the RSX's red-backlit instrument cluster: flat near-black ground, thin-bordered panels, monospace numerals, a single orange accent, amber LCD digits, 270° tick-mark arcs. Reuse its code, do not redraw it.

**Reuse directly:** copy Dipstick's `Design/` folder (Theme.swift, Components.swift, MPGGauge.swift, FormFields.swift) and fonts (Chakra Petch Medium + SemiBold, Share Tech Mono) into a shared Swift package, `DipstickDesign`. Check the code compiles on iOS 16 (a grep for common iOS 17-only APIs in Design/ found none; confirm with a real build and fix anything flagged, e.g. `onChange` signature or `@Observable`).

### 5.1 Tokens (dark default; light variants already in Theme.swift)
| Role | Dark |
|---|---|
| Ground | #07080A |
| Panel / border | #101216 / #23272E |
| Divider | #1C2026 |
| Control fill / border | #171A1F / #4A5260 (1.5 pt) |
| Text / muted / faint | #DCE6F2 / #8A94A3 / #5B6676 |
| Accent (orange) | #FF6A2B |
| Amber (LCD, caution) | #FFB000 |
| Red (alert) | #FF5A4A, pill bg #2A1210 |

Radii: panel list 18, tile 16, button 16, field 14. Minimum hit target 44 pt. Use `Theme.*` tokens only; no hard-coded colors in screens.

### 5.2 Type
Chakra Petch SemiBold for headings and buttons, Medium for body. Share Tech Mono for every number (`MonoNumber`, tight tracking, tightened decimal point). Small-caps labels: 10 pt, ~1.5 tracking, muted, uppercase. Units small and muted at the baseline.

### 5.3 Components
Reuse: `MonoNumber`, `ReadoutTile`, `SmallCapsLabel`, `SectionTitle`, `PanelList`, `BigActionButtonStyle`, `PrimaryButtonStyle`, `ChipButton`, `StatusLine`, `CountPill`, `OdometerView`.

New (build in the same style):
- **ArcGauge**: generalize `MPGGauge` to take `value, range, label, unit, zones`. Same 270° sweep, 28 tick capsules, orange value arc. Optional amber/red zone tick coloring; tick colors must differ in brightness, not just hue. Empty state "--".
- **LiveReadoutTile**: `ReadoutTile` plus a stale indicator (value dims to `Theme.faint` and shows a small "STALE" label after ~3 s without update) and optional highlighted border when an alert is active.
- **DualReadoutTile**: two values in one tile (fuel trims, STFT over LTFT).
- **SparklineTile**: 60 s line in `Theme.accent`, no axes.
- **ConnectionStatus**: `StatusLine` variant (searching / connecting / connected / stale / disconnected) with icon + text.
- **AlertBanner**: red pill-style banner, icon + text, haptic on appear.
- **GaugeZones**: per-item config for amber/red bands, driven by user thresholds (empty by default).

### 5.4 Rules (carried over from Dipstick)
- No backlit gradients, glows, textures or "sporty" fonts. Flat and calm.
- Never rely on color alone (icon + text for status). Support Dynamic Type where it doesn't break gauges, VoiceOver labels on every gauge ("Coolant temperature, 195 degrees"), and light mode.
- Do not use Acura/Honda logos, wordmarks, or copyrighted dashboard artwork.
- SwiftUI-native, small steps, do not commit unless asked.

### 5.5 "Cluster" theme: matching the real RSX gauges
Colin wants the Drive screen to match the physical cluster more closely than Dipstick does. Implement this as a second theme, **Cluster** (Settings > Theme: Dipstick / Cluster), so the rest of the app can stay Dipstick-styled. The Drive screen defaults to Cluster. Observed from a night photo of the car (IMG_8725):

- **Color:** essentially one color, a saturated red backlight (roughly #FF2A2A to #FF3B30; eyeballed from a phone photo, so sample properly from a calibrated straight-on photo before finalizing) on a pure black face. Ticks, numerals, needles and icons are all red. The only non-red elements are small green indicator lights (turn signals, cruise/lamp icons). The A/C knobs and shifter area are red-lit too, so red-on-black is the whole interior language.
- **Layout:** two large round dials side by side (tachometer on the left, speedometer on the right), a small temperature gauge (C to H) low on the left and a small fuel gauge low on the right, with a row of small indicator icons between the big dials. Mirror this: on Drive, the two big dials show the two most important live items; the two small gauges show coolant temp and battery volts.
- **Dials:** tick ring with numerals set just inside the ticks (tach shows 0-8 with "x1000 r/min"; speedo 0-80+), thin needle that tapers toward the tip with a dark round hub, and a small digital readout inside the speedo face. Needle sweeps clockwise from lower-left, most of a circle (on the order of 270°), same as Dipstick's arc gauge geometry.
- **Glow:** the real cluster glows (light bleeds around ticks and needles). Allow a very subtle bloom on needle and numerals ONLY in the Cluster theme, behind a "Glow" toggle, off in light mode. This is a deliberate exception to Dipstick's "no glows" rule.

Details from a second, clearer photo (dash lit, car parked):
- **Dial face:** each big dial has a thin red outer ring line, fine minor ticks all around, longer majors with numerals set inside. The tach (numerals 1-8, "x1000 r/min") has a thick red arc band over the 7-8 redline; the speedo has outer mph numerals (40-140) and a smaller inner dotted ring of km/h numbers. Mirror this: `ClusterDial` supports an outer ring and thick "zone" arcs (used for alert bands, e.g. coolant high, battery low/high).
- **Numeral style:** squarish, slightly wide sans in red. Chakra Petch (already in Dipstick) is a close match for dial numerals; use Share Tech Mono for the center digital readout.
- **Needle:** a thin straight line with a small dark hub, no counterweight tail.
- **Other elements to echo:** a vertical gear indicator column (P R N D M) inside the tach (the car's own; do not duplicate in the app), a seven-segment red LCD odometer to the right of the speedo (reuse Dipstick's `OdometerView` idea, red in Cluster theme), a small temperature gauge (C at the bottom, H at the top, thermometer icon) low left and a small fuel gauge (E/F with pump icon) low right. These small gauges can host extra app readouts (e.g. intake air temp) in the same style.
- The car's own cluster already shows rpm, speed, coolant (loosely) and fuel, so the app's big dials default to what the cluster can't show precisely: exact coolant temperature and battery voltage.

Build notes:
- Add a `ClusterDial` view (new, not a variation of `ArcGauge`): needle + tick ring + numerals on black, driven by `value, range, tickStep, majorEvery, label, unit`. Needle drawn as a tapered `Path` with a hub circle; animate with a short spring so it feels like a real needle but never lag more than ~0.3 s behind data.
- Theme tokens for Cluster: ground #000000, face ring/ticks/needle/numerals red (token `clusterRed`, start #FF2D2D), dim red for inactive ticks (clusterRedDim, ~35% opacity), indicator green (#3DDC57-ish), amber for caution. Keep red-vs-amber distinguishable by icon and text as well as color; red on black is also harder to read for some color-blind users, so keep numerals large and bright.
- Numeral font: use Share Tech Mono or Chakra Petch to start. Do NOT copy Acura/Honda logos, wordmarks, or the exact factory numeral artwork. An evocative match is fine; a trace of the factory face is not.
- Night/day: real cluster dims with the dash-light dial, so provide a brightness slider and an "auto-dim by time of day" option; the iPhone 8 needs a very dim mode (avoid blinding the driver).

To get this exactly right, Colin will provide: (1) a straight-on photo of the cluster with ignition on and dash lights on, taken from the driver's eye position, (2) one close-up of each big dial face. Sample the real red from those (not from the current angled night shot, where the camera clipped the brightest areas) and trace tick spacing and needle angle range from them.

---

## 6. Architecture
Two targets, one shared package.

- `OBDKit` (Swift package, iOS 16+, no UI): `OBDTransport` protocol; `MockTransport` (replays recorded ELM327 responses; tests and demo); `BLETransport` (CoreBluetooth); ELM327/STN command layer (init sequence, long timeouts for K-line init, `>` prompt parsing, NO DATA / UNABLE TO CONNECT / BUS INIT handling); PID registry with decoders and unit tests for every PID; DTC database with plain-English text; polling scheduler; connection manager (auto-reconnect, ignition off/on, stale detection); raw logging.
- `DipstickDesign` (Swift package): the copied Design folder + fonts.
- `RSXGauges` app target (iOS 16): the screens in section 3.
- Later: macOS/CLI target on the same `OBDKit` with a serial/TCP transport.

Polling: fast items (fuel trims, O2) every cycle; slow-changing (coolant, intake temp) every few seconds; battery voltage via `ATRV` on its own timer; skip unsupported PIDs; auto-budget to ~6-8 req/s.

Logging: every raw command/response to a file (essential for the first real connection), plus CSV export of readings.

### BLE reference for the OBDLink CX
- UART service `0000FFF0-0000-1000-8000-00805F9B34FB`
- Notify (receive): `0000FFF1-...`; Write (send): `0000FFF2-...` (both write types)
- Chunk writes using `maximumWriteValueLength(for: .withoutResponse)`; buffer notifications and parse after the `>` prompt.
- Bonding only works for the first 5 minutes after the adapter powers on, so pair right after plugging it in. The CX does not appear in iOS Settings > Bluetooth; pair inside the app.

## 7. Dipstick integration
Do not rebuild maintenance reminders here. Dipstick owns maintenance, fuel, mileage and trips.
- v1 (no coupling): export-only. "Log this to Dipstick" on a code, and "Share trip summary", via a share sheet or a shared file; no cross-app database access.
- v2 (if wanted): App Group + a small shared file or an App Intent in Dipstick (it already has `LogFillUpIntent`) so the gauge app can push: odometer snapshot, DTC event as a maintenance note, trip max/avg values. Dipstick needs iOS 17, so the iPhone 8 can only participate through export files. Decide the data format with Dipstick's models (`Vehicle`, `MaintenanceEntry`, `Trip`) in view; keep CloudKit-compatible constraints in mind there (optional/default fields, no unique).

## 8. Build phases
1. `OBDKit`: mock transport, command layer, PID decoders, DTC table, unit tests. No hardware needed.
2. `DipstickDesign` package extraction; confirm it builds on iOS 16.
3. SwiftUI screens on mock data: Drive, Live, Codes, Settings.
4. BLETransport and first real connection (CX in hand). Capture the log; verify PID support, `ATRV`, and O2 format; fix decoders.
5. Alerts, Reference, Dipstick export.
6. iPhone 8 polish (sizes, brightness, always-on, landscape). Kiosk via Guided Access or Apple Configurator Single App Mode (phone is already supervised).
7. Later: computer version.

## 9. Open questions
- Final alert thresholds: set by Colin using the Threshold Helper and the starting values in 3.4; confirm the coolant "normal" band from his own logs, and look up the RSX thermostat and fan-switch temperatures if he wants a firmer number.
- Which PIDs the RSX answers, and whether the O2 sensor is narrowband or wide-range.
- Whether OBDLink's own app can read 2003 RSX ABS/SRS (ask OBDLink support).
- Whether to match the real cluster beyond Dipstick's look (needs a photo).
- v1 vs v2 Dipstick integration.
