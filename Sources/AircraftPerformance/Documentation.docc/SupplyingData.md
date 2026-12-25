# Supplying aircraft data

Give the library the data packages of the aircraft you support.

## Overview

The library ships no aircraft data. The separate package
[AircraftData](https://github.com/SF50-TOLD/AircraftData) has data packages for 58 aircraft types,
extracted from their flight manuals, and its README shows how to add only the ones you need. You can
also supply packages of your own.

A data package is a directory named for its aircraft type's id. An ``AircraftCatalog`` finds
packages in the places you name:

```swift
let catalog = try AircraftCatalog(directories: [dataDirectory])
for id in catalog.aircraftTypes {
  let summary = try catalog.summary(of: id)
  print(summary.id, summary.title, summary.configurations)
}
```

Each place is either a package itself or a directory of packages. A catalog lists its aircraft
without opening any of them, and reads each package once, when you first ask for it. Keep one
catalog for as long as your app runs, and share it freely.

### Data in a Swift package

A Swift package is a good way to share data between apps. Copy each data package into a target as a
resource, and expose the target's bundle:

```swift
.target(name: "CommuterData", resources: [.copy("commuter")])
```

Use `.copy` rather than `.process`, which would flatten the directories. Then pass the bundles to
the catalog, which looks in each one's resources:

```swift
let bundled = try AircraftCatalog(bundles: [commuterData])
```

With one target for each aircraft, and package traits to choose among them, an app carries only the
aircraft it needs.

### What a package holds

```text
commuter/
  manifest.json
  residuals.json
  afm/
    takeoff/ground-roll.csv
    landing/ground-roll.csv
    regressions/takeoff-ground-roll.json
```

- `manifest.json` says what the package contains and how its parts combine: the manuals and
  configurations, the tables and what each one gives, the corrections, the choices a table depends
  on, the operating limits, the notes, and what the manual refuses.
- Each CSV file is one printed table: a column for each input, then the value.
- `regressions` holds the equations that approximate some of the tables, by configuration.
- `residuals.json` says how far each equation lies from its table.

This is format 3 of the package. ``PerformancePackage/supportedFormats`` lists the formats the
library reads. A package also names the features it relies on beyond the core of its format, and one
that names a feature outside ``PerformancePackage/supportedFeatures`` is refused: read without it,
some of its figures could be wrong.

The invented packages in the library's tests are small, complete examples.

### When a package can't be read

``AircraftCatalog/package(_:)`` throws a ``PerformanceDataError`` when there is no such package, a
file is missing or damaged, or the format or a feature isn't supported. It throws a ``Refusal`` of
kind ``Refusal/Kind/invalidPackage`` when the manifest contradicts itself.

```swift
do {
  _ = try catalog.package("glider")
} catch PerformanceDataError.notBundled(let aircraft, let available) {
  print("No data for \(aircraft), only for \(available)")
}
```

A table is read when a calculation first needs it. One that is damaged gives no figure then, and the
report says so.

## Topics

### Finding packages

- ``AircraftCatalog``
- ``AircraftTypeSummary``
- ``PerformancePackage``
- ``PerformanceDataError``
