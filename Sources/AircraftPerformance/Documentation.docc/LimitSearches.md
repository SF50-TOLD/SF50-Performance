# Finding the highest weight or temperature

Ask how heavy the aircraft can be, or how hot the day, for one runway.

## Overview

Four searches try a request again and again with another weight or temperature:

- ``PerformanceCalculator/maxTakeoffWeight(_:minimumWeight:)``
- ``PerformanceCalculator/maxLandingWeight(_:minimumWeight:)``
- ``PerformanceCalculator/maxTakeoffTemperature(_:)``
- ``PerformanceCalculator/maxLandingTemperature(_:)``

```swift
let search = calculator.maxTakeoffWeight(request)

if let limit = search.limit {
  print("Up to \(limit)")
}
print(search.bindingConstraint as Any, search.limitName as Any)
```

The value being searched for in your request is ignored. Everything else counts, including your
safety factors, the obstacle and the runway's condition.

### What a search checks

A value passes when the aircraft has lengths there that fit the runway, no operating limit is
exceeded, the climb clears the obstacle, the go-around meets its gradient, and the weight is under
every limit weight the manual gives.

Reports only warn beyond a limit, but a search stops at it. A request that breaks a limit the search
can't change, such as too much fuel, has no answer.

### The answer

``LimitSearchResult/limit`` is the highest value tried that passes. Values are tried in steps of 50
lb or 20 kg, and of 1 °C or 2 °F, depending on the package's unit.

``LimitSearchResult/bindingConstraint`` says what stops it going higher, and
``LimitSearchResult/limitName`` which limit it is, if it has a name. When nothing passes, the limit
is nil and the constraint says what was in the way:

```swift
var short = request
short.contamination = .drySnow
let none = calculator.maxTakeoffWeight(short)
if none.limit == nil {
  print("No weight works: \(none.bindingConstraint as Any)")
}
```

The constraint is nil only when the search stopped to ask something. The question is then in
``LimitSearchResult/questions``.

### Read it with care

- ``LimitSearchResult/isNonMonotonic`` is true when some *lower* value fails. Lighter or colder isn't always better, for example
  where a table ends. Don't treat every value below the limit as safe without computing it.
- ``LimitSearchResult/reliesOnOffscaleData`` is true when a figure at the limit was read at the edge of its data or
  beyond it.
- ``LimitSearchResult/notes`` are those of the report at the limit. They matter as much here as anywhere else.
- ``LimitSearchResult/range`` is what was searched. A limit at its top, with the constraint
  ``BindingConstraint/AFMData``, means that the data ends there, not the aircraft's ability.

## Topics

### Results

- ``LimitSearchResult``
- ``BindingConstraint``
