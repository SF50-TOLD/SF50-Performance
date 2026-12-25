# Runway conditions and condition codes

Describe a wet or contaminated runway, and know what you get when the manual has nothing for it.

## Overview

Say what the runway is like, not which of the manual's choices to use. The surface is part of the
``RunwayInput``, and what lies on it is a ``Contamination``:

```swift
var wet = request
wet.contamination = .wetRunway

var slushy = request
slushy.contamination = .waterOrSlush(depth: .init(value: 0.2, unit: .inches))

var coded = request
coded.contamination = .rwyCC(5)
```

The library finds the values that describe this runway among those the aircraft's manual has.
Manuals differ a great deal. One has tables for each contaminant and depth, another a single factor
for wet grass, and many have nothing.

### What you can get

1. **The manual has data for the condition.** The figure is for it.
2. **It has data for several conditions that fit.** The library asks which one. The figure has no
   value, and the report's questions list the choices.
3. **It permits the condition but has no data for it.** You get the *dry* figure, with the warning
   `runway_condition_not_applied` and the contaminated safety factor from your
   ``PerformancePolicies``. That figure is safe only with its warning, so show them together. On turf
   this goes for a wet runway and for a runway condition code, and not for any other condition.
4. **It may have data that the package doesn't hold, or it prohibits the runway.** There is no
   figure.

The library never uses one condition in place of another. A manual with a table for slush gives
nothing for dry snow because of it.

```swift
let report = calculator.takeoff(slushy)
let isDryFigure = report.notes.contains { $0.code == "runway_condition_not_applied" }
```

### Depth

Water, slush and wet snow have a depth. Beyond the depths the manual covers there is no figure, and
the note names the nearest depth it has. Where you give no depth and the manual has data for only
one, that one is used and the note `assumed_depth` says so.

### Turf

On turf, the only condition manuals commonly cover is wet grass. A wet turf runway gets the manual's
figures for wet grass if it has them. If the manual permits wet grass but has nothing for it, you get
the dry figure with its warning, as on pavement. Snow, slush and standing water on turf get no
figure.

A runway condition code on turf can also get the dry figure, whatever the code. Look for
`runway_condition_not_applied` before you take a length on turf as one for the condition.

### Condition codes

A runway condition code runs from 6, dry, to 0, no braking at all. Give it as
``Contamination/rwyCC(_:)``.

| Code | What happens |
| --- | --- |
| 6 | The runway is dry |
| 0 to 5, and the manual has figures by code | You get those figures |
| 0 to 5 on pavement, and it hasn't | The library asks which condition it is, or gives the dry figure with a warning if the manual has none |
| 5 on turf | The runway is taken as wet grass if the manual has data for it, with the note `assumed_runway_value` |
| 0 to 4 on turf | There is no figure if the manual has data for wet grass, which would understate the distance |
| 0 to 5 on turf, and the manual has nothing for wet grass | You get the dry figure, with the warning `runway_condition_not_applied` and the contaminated safety factor |

Two things to know about figures given by code:

- They already carry a margin. Your safety factor isn't applied, and
  `rwycc_safety_factor_not_applied` says so.
- Some manuals give only one length by code, often the distance and not the ground run. The other
  has no value, with the warning `no_length_for_condition`. Don't fill it in with the dry run.

### Work out the runway yourself

``RunwayConditionResolver`` finds the values for a runway without computing a report. Pass its
result to a ``Calculation`` as ``Calculation/runway``.

```swift
let resolution = RunwayConditionResolver().resolve(
  surface: .paved,
  contamination: .wetRunway,
  phase: .landing,
  for: aircraft,
  given: [:]
)
switch resolution {
  case .success(let runway): print(runway.choices)
  case .failure(let refusal): print(refusal.message)
}
```

## Topics

### Describing a runway

- ``RunwayInput``
- ``SurfaceType``
- ``Contamination``
- ``NOTAMInput``

### Finding its values

- ``RunwayConditionResolver``
- ``RunwayResolution``
- ``AssumedRunwayValue``
