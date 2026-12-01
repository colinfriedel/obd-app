# CarPlay entitlement request (draft)

Submit at https://developer.apple.com/contact/carplay

Colin submits this (it includes agreeing to Apple's terms). The exact form fields are
only visible after signing in, so paste from whichever version fits.

## Short answers

- **App name:** RSX Gauges
- **Bundle ID:** com.colinfriedel.RSXGauges
- **Team ID:** 7JB6DQH6B7
- **App type / category:** Driving task (`com.apple.developer.carplay-driving-task`)
- **Organization:** individual developer
- **Availability:** in development; planned for TestFlight first, then the App Store

## Description, short

RSX Gauges shows a driver the condition of their own vehicle and warns them when it needs
attention, using a Bluetooth OBD-II adapter. It was built around a 2003 Acura RSX and also reads
other OBD-II cars. In CarPlay it would
show one simple screen with coolant temperature, battery voltage, estimated fuel remaining and
estimated range (where the fuel estimate is available), and warn when coolant temperature or battery voltage leaves its safe range so the driver can
stop before the engine is damaged or the car is stranded.

## Description, full

**What it does.** RSX Gauges connects to an OBDLink CX Bluetooth LE adapter in the vehicle's
OBD-II port. The iPhone app reads vehicle data from OBD-II cars. For the 2003 RSX it was
built around, it also estimates fuel from engine readings and logged fill-ups. The app raises alerts when a reading leaves its safe range. The RSX's dashboard has
no voltmeter and no estimate of remaining range.

**Why it is needed while driving.** An overheating engine or failing alternator develops
during a drive and needs a decision then: pull over, or drive straight home. Remaining range
is needed to decide whether to stop for fuel. Today the driver would have to look at the phone.
A glance at the CarPlay screen is safer.

**What CarPlay would show.**
- One screen built from Apple's standard templates, with four items: coolant temperature,
  battery voltage, fuel remaining and range.
- A CarPlay alert when coolant temperature or battery voltage is out of range.

**What CarPlay would not show.**
- No real-time engine data such as RPM, throttle or speed, and no performance or racing
  features. The four values change slowly, and the screen would refresh no more than once
  every 10 seconds.
- No setup, pairing, settings, trouble-code reading or code clearing. Those stay on the iPhone.
- No ads or accounts. The app controls nothing in the vehicle from CarPlay.

**Status.** The iPhone app is working and is tested in the vehicle. It already shows
these readings through a Live Activity, which appears on the CarPlay Dashboard. The CarPlay app itself has not been built; I would
build it once the entitlement is approved and follow the CarPlay Developer Guide.

## Before submitting

- [ ] Be comfortable with the availability line: it tells Apple a TestFlight/App Store release is planned.
- [ ] Confirm the dashboard statement (no voltmeter, no range readout).
- [ ] Test the fuel estimate and the new tile in the car, since "Status" says the app is tested.
- [ ] Read the driving task section of the current CarPlay Developer Guide, including the 10-second rule.
