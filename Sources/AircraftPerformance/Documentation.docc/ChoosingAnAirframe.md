# Choosing an airframe and its options

Say which airplane you fly, find the configurations it may use, and offer the choices that matter.

## Overview

One aircraft type covers many airplanes. They differ by serial number, by the modifications they
embody and by the equipment they carry, and a manual's figures are often for only some of them. An
``Airframe`` is what you know of yours.

Every field is optional, and nil means *unknown*, not *none*. Leave out a field and nothing is ruled
out by it. An empty ``Airframe/embodied`` says the airplane has no modifications at all.

```swift
let package = try catalog.package("trainer")
let airframe = Airframe(serial: "TR0150", embodied: ["flap-kit", "fairings"])
```

The names you can use for modifications are in ``PerformancePackage/modifications``, and the models
in ``PerformancePackage/models``.

### Pick a configuration

A configuration is a base manual with the supplements that go with it.
``Aircraft/candidates(in:for:)`` lists those an airframe may fly:

```swift
let candidates = Aircraft.candidates(in: package, for: airframe)
let aircraft = try Aircraft(
  package: package,
  configuration: candidates[0],
  airframe: airframe,
  equipment: ["brakes": "drum"]
)
```

If there are several, ask the user. ``PerformancePackage/configurations`` and
``PerformancePackage/documents`` say which manuals each is made of.

The names are plain strings, so you can save them: ``AircraftTypeID``, ``ConfigurationID``,
``Airframe`` and ``Choices`` are all `Codable`. Save those rather than the ``Aircraft``, and build
it again from the catalog.

### Offer the choices

Manuals print different tables for different flap settings, runway surfaces, techniques and
equipment. Each of these is an *axis*, with a set of values. There are two kinds:

- **Equipment** belongs to the airplane. Give it once, when you make the ``Aircraft``.
- **Operational** choices belong to the flight. Give them in the ``Loadout`` of each request.

``Aircraft/options(for:given:)-(Phase,_)`` lists the axes that a phase's figures depend on, what
each value would give, and what happens if you choose nothing:

```swift
for axis in try aircraft.options(for: .takeoff) {
  print(axis.variation.axis, axis.defaultChoice)
  for option in axis.options {
    print("  \(option.label): \(option.availability)")
  }
}
```

Use it to build a picker. ``AxisOption/availability`` says whether a value has data, and
``AxisOption/prohibitions`` whether the manual rules it out.

```swift
let loadout = Loadout(
  weight: .init(value: 2200, unit: .pounds),
  choices: [.flaps: "ten", "technique": "normal"]
)
```

A report shows more than the phase's principal figures. To offer every choice that something in it
depends on, such as a choice that only a limit weight reads, ask about all that it shows:

```swift
let calculator = PerformanceCalculator(aircraft: aircraft)
let options = try aircraft.options(for: calculator.landingIdentities)
```

``PerformanceCalculator/takeoffIdentities``, ``PerformanceCalculator/climbProfileIdentities(of:)``
and ``PerformanceCalculator/timeFuelDistanceIdentities`` list the other reports' figures.

Don't offer the runway's surface and condition this way. Describe the runway itself, and the library
finds the values that fit it, as <doc:RunwayConditions> explains.

### Defaults and questions

An axis you leave alone takes a default when the package leaves only one sensible value: the
manual's baseline, a value the airframe or another choice implies, or the only value with data.
Otherwise the library asks instead of guessing. The figures that depend on the axis have no value,
and the report's ``TakeoffReport/questions`` hold a ``ChoiceQuestion`` with the values to choose
from.

``ResolvedChoices/origins`` says where each value came from:

```swift
let settled = try aircraft.choices(for: .takeoff, given: loadout.choices)
for (axis, origin) in settled.origins {
  print(axis, settled.selection[axis] as Any, origin)
}
```

### Ask what else a figure needs

``Aircraft/requiredInputs(for:choices:)`` lists the inputs that some figures read, with their units
and which other inputs can stand in for them.

```swift
let inputs = try aircraft.requiredInputs(for: [.takeoffGroundRoll], choices: loadout.choices)
```

A report supplies the weight, the runway and the weather by itself. Put anything else, such as a
center of gravity, in ``Loadout/additionalInputs``.

## Topics

### The airplane

- ``Aircraft``
- ``Airframe``

### Its choices

- ``Choices``
- ``AxisOptions``
- ``ResolvedChoices``
- ``ChoiceQuestion``
