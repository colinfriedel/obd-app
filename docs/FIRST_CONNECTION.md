# First real connection (phase 4)

The Bluetooth code has never talked to a real OBDLink CX: the simulator has no Bluetooth. This
run is where it gets proven, and where the decoders get checked against the RSX.

## 1. Install on the iPhone 17 Pro

1. `xcodegen generate`, open `RSXGauges.xcodeproj`, plug in the phone, pick it as the run destination.
2. Signing uses the same team as Dipstick (set in `project.yml`). Press Run.
3. The first launch asks for Bluetooth permission only when you turn Demo mode off or open
   More › Adapter. Allow it.

## 2. Pair (in the driveway, ignition off is fine)

1. Plug the CX into the connector under the dash by the accelerator pedal.
2. **Within 5 minutes**, open More › Adapter and tap the OBDLink in the Nearby list.
   The CX only accepts bonding for 5 minutes after it powers on.
3. Accept the iOS pairing prompt. The CX won't appear in iOS Settings › Bluetooth; that's normal.
4. Tapping the adapter turns Demo mode off. The status should go *Searching → Resetting adapter →
   Waking the car's computer*. With the ignition off it then says *Waiting for car · ignition on?*

If pairing fails, unplug the CX, plug it back in, and try again inside the 5-minute window.

## 3. Connect to the car

1. Start the engine and let it idle until the coolant is warm (the fan has cycled once).
2. The first request triggers the K-line bus init, which can take up to ~10 s.
   Status should reach *Connected · ISO 14230* (or ISO 9141).
3. Check Drive: coolant and battery dials moving, STFT and O2 changing.

## 4. Run the connection report

More › Connection report › **Run connection report** (takes ~10 s; live polling pauses).
Then **Share report** and **Share raw log** (AirDrop to the Mac is easiest).

## 5. Drive for ~10 minutes

A mix of idle, cruise and a couple of firm accelerations. Then More › Log export:
share the raw log for that session and the readings CSV.

## What to send back

- The connection report text.
- The raw log from the report session and from the drive.
- The CSV.
- Anything that looked wrong: a reading that seemed off, a stall in updates, a disconnect, a crash.

## What the report settles

| Question | Where to look |
| --- | --- |
| Which PIDs the RSX answers | "Supported" list; Live hides the rest automatically |
| Battery from `ATRV` works | "Battery (ATRV)" row; if it's empty we fall back to PID 42 |
| O2 narrowband or wide-range | "O2 sensor" section; if wide-range, Drive switches to the lambda decoder |
| Real K-line speed | "K-line speed"; the poll budget is learned from this automatically |
| Protocol | ISO 14230 (KWP fast/slow init) or ISO 9141; we can pin it to skip auto-detect |

Once the log is in, the next step is replaying it through `MockTransport` in the tests, so every
decoder is checked against your car's real bytes.

## Results (Nov 27, 2026)

| Question | Answer |
| --- | --- |
| Protocol | ISO 9141-2 (`ATDPN` A3) |
| Supported PIDs | 01 03 04 05 06 07 0B 0C 0D 0E 0F 11 13 15 1C 34 |
| Battery from `ATRV` | Works: 14.2-14.6 V running |
| O2 | Wide-range air-fuel sensor upstream (PID 34, lambda + current), narrowband downstream (PID 15). No PID 14. |
| VIN (Mode 09) | Not supported |
| K-line timing | ~105 ms per request. The ECU ignores a request sent right after its reply, so the adapter waits 60 ms between requests and widens that if replies get missed. |

The raw logs are in `OBDKit/Tests/OBDKitTests/Fixtures`; `RealCarLogTests` decodes and replays them.
