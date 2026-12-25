# Computing a takeoff

Open a data package, describe the flight, and read the report.

## Overview

A calculation takes four things: an aircraft, the weather, what the aircraft carries, and a runway.

### Open the data

An ``AircraftCatalog`` finds data packages. An ``Aircraft`` is one airplane flying under one of a
package's configurations, which is a base manual with a set of supplements.

```swift
let catalog = try AircraftCatalog(directories: [dataDirectory])
let aircraft = try Aircraft(package: catalog.package("commuter"), configuration: "afm")
```

### Describe the flight

Every quantity is a `Measurement`, so give it in whatever unit you have.

```swift
let conditions = Conditions(
  windDirection: .init(value: 20, unit: .degrees),
  windSpeed: .init(value: 10, unit: .knots),
  temperature: .init(value: 25, unit: .celsius),
  seaLevelPressure: .init(value: 30.02, unit: .inchesOfMercury)
)
let runway = RunwayInput(
  id: "36",
  elevation: .init(value: 0, unit: .feet),
  trueHeading: .init(value: 360, unit: .degrees),
  gradient: 0,
  length: .init(value: 5000, unit: .feet),
  takeoffRun: nil,
  takeoffDistance: nil,
  landingDistance: nil,
  surfaceType: .paved,
  notam: nil,
  airportVariation: .init(value: 0, unit: .degrees)
)
let request = RunwayRequest(
  conditions: conditions,
  loadout: Loadout(weight: .init(value: 2500, unit: .pounds)),
  runway: runway
)
```

Wind directions and runway headings are degrees true.

### Read the report

```swift
let calculator = PerformanceCalculator(aircraft: aircraft)
let report = calculator.takeoff(request)

switch report.results.takeoffRun.value {
  case .value(let run):
    print("Ground run: \(run)")
  case .valueWithUncertainty(let run, let uncertainty):
    print("Ground run: \(run) ± \(uncertainty)")
  case .offscaleHigh, .offscaleLow, .notAvailable, .notAuthorized, .invalid:
    print("No ground run")
}

for note in report.notes {
  print(note.severity, note.code, note.message())
}
```

Computing a report never throws. A figure the manual doesn't give has a ``Value`` without a number,
and a note that says why. Show the notes beside the figures they are about: a figure for a wet
runway, say, may be the dry one with a warning, and is safe only with it.

## Topics

### Next steps

- <doc:SupplyingData>
- <doc:ChoosingAnAirframe>
- <doc:RunwayReports>
