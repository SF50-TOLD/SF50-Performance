# Reading takeoff and landing reports

Get the lengths, speeds and climb of a takeoff or landing, and see how each was worked out.

## Overview

``PerformanceCalculator/takeoff(_:)`` and ``PerformanceCalculator/landing(_:)`` take the same
``RunwayRequest`` and compute everything the aircraft's manual gives for the phase.

```swift
let takeoff = calculator.takeoff(request)
let landing = calculator.landing(request)

print(takeoff.results.takeoffRun.value)
print(takeoff.results.takeoffDistance.value)
print(landing.results.landingDistance.value)
print(landing.results.Vref.value)
```

Manuals differ in what they give. Some have a distance over an obstacle, in
``TakeoffResults/takeoffDistance``, and others a field length, in
``TakeoffResults/takeoffFieldLength``. A ``RunwayPerformance`` made from a report holds whichever
one the aircraft has. ``TakeoffReport/unavailableFields`` lists the fields the package doesn't
define at all, which a user interface can leave out.

### A figure and its value

Each field is a ``ReportFigure``. Its ``ReportFigure/value`` is a ``Value``, which is one of:

| Case | Meaning |
| --- | --- |
| ``Value/value(_:)`` | A figure, with no uncertainty stated |
| ``Value/valueWithUncertainty(_:uncertainty:)`` | A figure read from an equation, with its standard deviation |
| ``Value/offscaleHigh(clamped:)``, ``Value/offscaleLow(clamped:)`` | An input lies above or below the data |
| ``Value/notAvailable`` | The manual has no data for this |
| ``Value/invalid`` | The request can't be computed as it stands, for example because it needs a choice |

Pass on the reason rather than putting another figure in its place.

### The runway

A report compares each length with what the runway declares, less any shortening in its
``NOTAMInput``. It warns with codes such as `takeoff_distance_exceeds_available`. If the package
gives no takeoff run, the takeoff distance has to fit the run available too. If there is no length to
compare at all, it warns with `runway_not_checked`. That means *unknown*, not *fits*.

``RunwayRequest/contamination`` and ``RunwayRequest/obstacle`` start from the runway's NOTAM, and
you can change them:

```swift
var obstructed = request
obstructed.obstacle = Obstacle(
  height: .init(value: 200, unit: .feet),
  distanceFromDepartureEnd: .init(value: 5000, unit: .feet)
)
let climbOut = calculator.takeoff(obstructed)
print(climbOut.climbRequirement as Any)
```

``TakeoffReport/climbRequirement`` is the gradient the obstacle requires, and the report warns when
the takeoff climb doesn't meet it.

### Your own margins

``PerformancePolicies`` holds what you add to the manual's figures. By default it adds nothing.

```swift
var cautious = calculator
cautious.policies = PerformancePolicies(
  safetyFactorDry: 1.15,
  safetyFactorContaminated: 1.3,
  VREFAdditive: .init(value: 5, unit: .knots)
)
let factored = cautious.landing(request)
```

The runway decides which safety factor applies:

- the dry one on a dry runway, and on one given as ``Contamination/wetRunway`` that the manual has
  data for
- the contaminated one on any other contaminated runway, and wherever a dry figure stands in for a
  condition the manual has nothing for
- neither on a length read by runway condition code, which already carries a margin

A runway given by a code below 6 is a contaminated one, even where code 5 on turf is read as wet
grass. The same wet grass therefore takes the dry factor as ``Contamination/wetRunway`` and the
contaminated factor as `rwyCC(5)`.

Don't make the contaminated factor smaller than the dry one.

### How it was worked out

``ReportFigure/breakdown`` starts from the printed figure and lists each step to the final one:

```swift
if let breakdown = factored.results.landingDistance.breakdown {
  print("Table: \(breakdown.base)")
  for step in breakdown.adjustments {
    print("\(step.label): \(step.before) to \(step.after)")
  }
}
```

Corrections aren't always multiplied together. Many manuals make each one a share of the printed
figure and add them, so show ``PerformanceAdjustment/before`` and ``PerformanceAdjustment/after``
rather than a factor. Where a figure was computed from another one, such as a contaminated distance
from a dry run, the steps of that other figure are in ``Breakdown/components``.

### The go-around

``LandingResults/meetsGoAroundClimbGradient`` is a yes or no that some manuals print. Its
``ReportAnswer/value`` has neither when the manual prints no answer for these choices, or when the
inputs lie outside the answers it prints. Show that as "not published" or "not known", never as
"no".

## Topics

### Asking

- ``PerformanceCalculator``
- ``RunwayRequest``
- ``PerformancePolicies``

### Results

- ``TakeoffReport``
- ``LandingReport``
- ``ReportFigure``
- ``ReportAnswer``
- ``Breakdown``
