# Climb performance

Follow a climb through changing weather, and find its time, fuel and distance.

## Overview

A climb is flown to a *schedule*: a phase, with the choices that make it one way of climbing rather
than another, such as anti-ice on or off. ``Aircraft/climbSchedules(given:)`` lists those the
aircraft has data for, its default first.

The weather is a list of ``ClimbLevel`` values, from a winds aloft forecast for instance:

```swift
func level(_ feet: Double, _ celsius: Double, wind: Double) -> ClimbLevel {
  ClimbLevel(
    altitude: .init(value: feet, unit: .feet),
    conditions: Conditions(
      windDirection: .init(value: 270, unit: .degrees),
      windSpeed: .init(value: wind, unit: .knots),
      temperature: .init(value: celsius, unit: .celsius)
    )
  )
}
let levels = [level(1000, 13, wind: 5), level(5000, 5, wind: 20), level(9000, -3, wind: 35)]
```

A level's altitude is a pressure altitude. If its conditions have an altimeter setting, it is a true
altitude and the library corrects it. Between your levels the weather is interpolated, and figures
are also computed at every multiple of 500 ft.

### A climb profile

```swift
let loadout = Loadout(weight: .init(value: 2500, unit: .pounds))
let schedule = try aircraft.climbSchedules()[0]
let profile = calculator.climbProfile(
  ClimbRequest(
    loadout: loadout,
    schedules: [schedule],
    levels: levels,
    course: .init(value: 270, unit: .degrees)
  )
)

for level in profile.levels {
  guard let climb = level.climbData(for: schedule) else { continue }
  print(level.altitude, climb.rate.value, climb.speed.value, climb.gradient.value)
}
let distance = profile.distance(
  from: .init(value: 1000, unit: .feet),
  to: .init(value: 9000, unit: .feet),
  schedule: schedule
)
```

``ClimbProfile/distance(from:to:schedule:)`` and ``ClimbProfile/altitude(after:from:schedule:)``
leave the wind out, so allow for it yourself. The wind along the course matters only to manuals
whose climb figures take it. Without a ``ClimbRequest/course`` those are computed in still air, and
the note `still_air_assumed` says so.

Where a manual gives a rate of climb and no gradient, the gradient is worked out from the rate and
the true airspeed, and noted as `gradient_from_rate`. Turn that off with
``PerformancePolicies/derivesGradientFromRate``.

### Gaps

A climb can leave the data partway up. A distance across a gap is nil, so look for one:

```swift
if let gap = profile.firstGradientGap(
  from: .init(value: 1000, unit: .feet),
  to: .init(value: 9000, unit: .feet),
  schedule: schedule
) {
  print("No gradient from \(gap.altitude): \(gap.reason)")
}
```

``ClimbProfile/bandsWithoutGradient(from:to:schedule:)`` gives every band of altitudes without one,
to shade on a chart.

### Time, fuel and distance to climb

Some manuals print these from sea level up. ``PerformanceCalculator/timeFuelDistanceToClimb(_:)``
gives what lies between two levels:

```swift
let climb = calculator.timeFuelDistanceToClimb(
  ClimbSegmentRequest(loadout: loadout, from: levels[0], to: levels[2])
)
print(climb.time.value, climb.distance.value)
print(climb.fuelVolume.value, climb.fuelMass.value)
```

- A manual gives fuel by volume or by mass. Only one of ``ClimbTimeFuelDistance/fuelVolume`` and
  ``ClimbTimeFuelDistance/fuelMass`` has a value, and the library doesn't convert between them, as
  it doesn't know the fuel's density.
- The manual's allowance for air warmer than standard is included where it gives one. Don't add it
  again.
- Fuel for the start, taxi and takeoff isn't included.
- Safety factors don't apply to a climb.

## Topics

### Profiles

- ``ClimbRequest``
- ``ClimbSchedule``
- ``ClimbLevel``
- ``ClimbProfile``

### Between two altitudes

- ``ClimbSegmentRequest``
- ``ClimbTimeFuelDistance``
