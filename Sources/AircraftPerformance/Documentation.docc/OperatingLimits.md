# Operating limits

Read an aircraft's limits, and see what happens beyond them.

## Overview

A package records the operating limits its manuals print. ``Aircraft/limitations`` holds those that
may apply to your airframe:

```swift
let limitations = aircraft.limitations
if let maximum = limitations.maxTakeoffWeight() {
  print("Maximum takeoff weight: \(maximum)")
}
print(limitations.maxTailwind(.landing) as Any)
print(limitations.demonstratedCrosswind() as Any)
```

Each of these is nil when the manual sets no such limit. Some limits depend on a choice, such as the
flap setting, so pass the choices you are asking about:

```swift
let withAntiIce = limitations.maxTakeoffWeight(choices: [.antiIce: "on"])
```

For a limit without a function of its own, ask for its variable with
``AircraftLimitations/maximum(_:phase:choices:)`` or
``AircraftLimitations/minimum(_:phase:choices:)``. ``AircraftLimitations/applicable(choices:)``
gives every limit that may apply, and each ``OperatingLimit`` cites the page it is printed on.

### Beyond a limit

A report **warns** beyond a limit. It still gives the figure, if the manual has one, and adds a note
with the limit's name and value:

```swift
var heavy = request
heavy.loadout.weight = .init(value: 3100, unit: .pounds)
for note in calculator.takeoff(heavy).notes {
  if case .limitExceeded(let exceedance) = note.kind {
    print(note.code, exceedance.name)
  }
}
```

The reason is that you may need the figure to see how far over you are, and only the pilot knows
whether the limit applies to this flight. So don't read a figure as permission. A report can hold a
complete set of figures for a takeoff that isn't allowed.

The common limits have codes of their own:

| Code | Limit |
| --- | --- |
| `weight_above_maximum` | Takeoff or landing weight |
| `zero_fuel_weight_above_maximum` | Zero fuel weight |
| `fuel_exceeds_capacity` | Fuel |
| `crosswind_exceeds_limit`, `tailwind_exceeds_limit` | Wind |
| `elevation_outside_limits` | Airport elevation or altitude, too high or too low |
| `temperature_outside_limits` | Temperature, too hot or too cold |
| `limit_exceeded` | Any other, such as a ramp weight, a runway's slope or a choice the manual rules out |

`limit_not_checked` means that a limit couldn't be judged, for example because it depends on
something that wasn't given.

### The demonstrated crosswind

Many manuals print the strongest crosswind that was demonstrated, without making it a limit. A wind
above it gets the note `crosswind_exceeds_demonstrated`.
``AircraftLimitations/demonstratedCrosswind(choices:)`` gives that value, and
``AircraftLimitations/maxCrosswind(_:choices:)`` gives a real limit.

### Refusing instead

A single ``Calculation`` can refuse a figure beyond a limit. Set its ``Calculation/limits`` to
``LimitPolicy/refuse``. A limit search never goes past a limit, as <doc:LimitSearches> explains.

## Topics

### Limits

- ``AircraftLimitations``
- ``OperatingLimit``

### Exceeding one

- ``LimitExceedance``
- ``LimitPolicy``
