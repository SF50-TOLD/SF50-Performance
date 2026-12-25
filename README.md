# AircraftPerformance

[![CI](https://github.com/SF50-TOLD/SF50-Performance/actions/workflows/ci.yml/badge.svg)](https://github.com/SF50-TOLD/SF50-Performance/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Takeoff, landing and climb performance for airplanes, computed from the tables of their flight
manuals. This is the engine behind the [SF50 TOLD](https://github.com/SF50-TOLD/iOS) app.

**The library holds no aircraft data.** You add it, as [Aircraft data](#aircraft-data) explains.

## Disclaimer

This package has not been approved by the FAA, or by any manufacturer of aircraft, engines or
propellers, as an official source of performance information. Always verify performance information
with official sources. Use it for pre-flight planning only, never in the cockpit.

## Features

- **Takeoff and landing**: ground run, distance over an obstacle or field length, speeds, climb and
  limit weights, whichever the aircraft's manual gives, with each correction broken out
- **Runway conditions**: wet and contaminated runways and runway condition codes, never using one
  condition's figures for another
- **Climb**: gradient, rate and speed through a column of winds aloft, and time, fuel and distance
- **Limits**: the highest weight or temperature a runway allows, and what stops it going higher
- **Notes**: every report says what was assumed, held, extrapolated, exceeded or missing
- **Two readers**: the manual's printed tables, or equations fitted to them that state an
  uncertainty
- **Any figure in the data**: cruise, descent and the rest, one at a time

Where a manual gives no figure, the library gives none and says why. Where a limit is exceeded, it
gives the figure with a warning.

## Requirements

- Swift 6.4
- iOS 27, macOS 27, or Linux

## Installation

```swift
dependencies: [
  .package(url: "https://github.com/SF50-TOLD/SF50-Performance.git", from: "3.0.0")
]
```

Then add the product `AircraftPerformance`, of the package `SF50-Performance`, to your target's
dependencies.

Coming from 2.x? The [change log](CHANGELOG.md) has a migration table.

## Usage

```swift
import AircraftPerformance
import Foundation

let catalog = try AircraftCatalog(directories: [dataDirectory])
let aircraft = try Aircraft(package: catalog.package("commuter"), configuration: "afm")
let calculator = PerformanceCalculator(aircraft: aircraft)

let report = calculator.takeoff(
  RunwayRequest(
    conditions: Conditions(
      windDirection: .init(value: 20, unit: .degrees),
      windSpeed: .init(value: 10, unit: .knots),
      temperature: .init(value: 25, unit: .celsius),
      seaLevelPressure: .init(value: 30.02, unit: .inchesOfMercury)
    ),
    loadout: Loadout(weight: .init(value: 2500, unit: .pounds)),
    runway: runway  // a RunwayInput
  )
)

print(report.results.takeoffRun.value)
for note in report.notes {
  print(note.severity, note.message())
}
```

Every figure's `value` is a `Value`: a number, a number with its uncertainty, or the reason there is
none. Pass the reason on rather than putting another figure in its place, and show each report's
warnings beside its figures.

An uncertainty is one standard deviation, not a confidence interval or a safety margin.

## Aircraft data

From version 3.0.0 this library contains no performance data. The separate package
[AircraftData](https://github.com/SF50-TOLD/AircraftData) has data for 58 aircraft types, extracted
from their flight manuals. Its README shows how to add only the aircraft you need. You can also
supply packages of your own.

A data package is a directory named for its aircraft type's id:

```text
commuter/
  manifest.json                  what the package contains, and how its parts combine
  residuals.json                 how far each equation lies from its table
  afm/                           one directory for each manual
    takeoff/ground-roll.csv      one printed table: a column for each input, then the value
    regressions/ground-roll.json an equation fitted to a table, by configuration
```

The manifest describes the manuals and the configurations they make up, the corrections, the choices
a table depends on, the operating limits, and what the manual refuses. The library reads format 3 of
the package, and refuses one that relies on a feature it doesn't know.

`AircraftCatalog` takes directories, or the bundles of targets that hold packages as resources. The
invented aircraft in
[`Tests/AircraftPerformanceTests/Fixtures`](Tests/AircraftPerformanceTests/Fixtures) are small,
complete examples.

## Documentation

The library has a DocC catalog that covers supplying data, choosing an airframe and its options,
reading reports, notes and uncertainties, runway conditions, limits, limit searches and climb. In
Xcode, choose Product > Build Documentation.

## License

MIT; see [LICENSE](LICENSE). The license covers this package's code. It grants nothing in any
aircraft data you use with it.
