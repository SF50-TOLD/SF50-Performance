# Computing any figure

Get a figure that no report includes, such as a cruise range or a descent distance.

## Overview

Every figure in a package has an ``Identity``, such as `cruise/range`. ``Aircraft/identities`` lists
all that the aircraft has. A ``Calculation`` computes any one of them:

```swift
var inputs = Inputs()
inputs.set(.altitude, Measurement(value: 20_000, unit: UnitLength.feet))
inputs.set(.headwind, Measurement(value: 30, unit: UnitSpeed.knots))
inputs.set(.tailwind, Measurement(value: 0, unit: UnitSpeed.knots))

let calculation = Calculation(aircraft: aircraft, inputs: inputs)
let range = calculation.evaluate(.cruiseRange)

if let distance = range.measurement {
  print(distance)
} else if let refusal = range.refusal {
  print(refusal.message)
}
```

Ask ``Aircraft/requiredInputs(for:choices:)`` which inputs a figure takes. A calculation derives
what it can, but unlike a report it assumes nothing on your behalf. A missing input is a ``Refusal``
that names it in ``Refusal/missingInput``.

For the weather at an airport, ``EnvironmentInputs`` works out the inputs from ``Conditions`` and a
``RunwayInput``, and says where each came from.

A ``Figure`` holds more than a number: its ``Figure/statuses``, the ``Figure/documents`` it came
from, the ``Figure/contributions`` of each correction, and the limits it ``Figure/exceeded``. Show
its ``Figure/assumptions`` beside it. They are what the manual says its figures assume, such as a
reserve. One that has neither a value nor text only names the subject: read the manual's page to
learn whether the figure allows for it.

### Between two points

Manuals print the time, fuel and distance of a climb or descent as totals from one altitude.
``Calculation/segment(_:from:)`` gives the difference between two altitudes. The calculation's
inputs are those at the higher one, for a descent as well as a climb:

```swift
var bottom = Inputs()
bottom.set(.altitude, Measurement(value: 5000, unit: UnitLength.feet))
let descent = calculation.segment("descent/descent-distance", from: bottom)
```

### Ranges and schedules

Some results have two parts, such as a range of speeds, or a climb speed given as an airspeed and a
Mach number. ``PerformancePackage/composites`` lists them, and ``Calculation/composite(_:)``
computes one:

```swift
let speeds = calculation.composite("climb/speed-schedule")
```

## Topics

### Calculating

- ``Calculation``
- ``Inputs``
- ``EnvironmentInputs``

### Results

- ``Figure``
- ``CompositeFigure``
- ``Refusal``
