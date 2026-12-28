# Tables, equations and uncertainty

Choose between the manual's printed figures and equations fitted to them, and read an uncertainty
correctly.

## Overview

A manual prints a table: a figure for each of a few weights, altitudes and temperatures. The library
can read it in two ways, which you choose with ``PerformanceCalculator/reader``.

| ``TableReaderPreference`` | What it does |
| --- | --- |
| ``TableReaderPreference/lookup`` | Interpolates between the printed figures. This is the default |
| ``TableReaderPreference/preferEquation`` | Uses an equation fitted to the table if there is one, else the printed figures |
| ``TableReaderPreference/equationOnly`` | Uses equations, and gives no figure that needs a table without one |

```swift
let byTable = PerformanceCalculator(aircraft: aircraft)
let byEquation = PerformanceCalculator(aircraft: aircraft, reader: .preferEquation)
```

**Plan with the table.** Its figures are the manual's own. An equation is a smooth approximation of
them, useful for two things: it says how uncertain it is, and it can be read beyond the printed
figures. What it gives there is speculative, and no manual stands behind it.

### Reading a table

Between two printed values, a lookup interpolates in a straight line. Some manuals tell you to use
the next more conservative printed value instead. Set ``PerformanceCalculator/mode`` to
``ReadMode/grid`` for that.

Beyond the printed values a lookup gives no figure, with one exception. Where the package allows it,
an input that is past the table on the conservative side, such as a weight below the lightest
printed, is read at the table's edge. The figure is then the printed one for the edge, and the
report has the note `input_held`.

### Reading an equation

Beyond the printed values an equation carries on, as far as the package says it still describes the
table. The report notes each input that was beyond them, with the nearest value the manual prints,
under `offscale_high` or `offscale_low`. Past the package's bound:

- on the side that improves performance, the input is held at the bound and noted as `input_held`
- on the side that worsens it, there is no figure

A climb or a descent between two altitudes is the difference of the figures at its ends. An input
that differs between the ends is never held at the start: the figure there would be too large, and
the climb too short. So there is no figure for a start beyond the bound on either side.

A figure read where the manual prints nothing has the status ``DataStatus/estimated``.

With ``TableReaderPreference/preferEquation`` the choice is made for each figure separately. One
report can hold a ground run read by equation and a speed looked up in a table. ``Figure/reader``
says which was used:

```swift
let run = byEquation.takeoff(request).results.takeoffRun
print(run.figure?.reader as Any, run.isOutsideData)
```

Operating limits that come from tables are always looked up, whichever reader you choose.

### Rules for one reader

A package may have a correction or a refusal for tables only, or for equations only. The table reader
keeps to what the manual states. The equations may also estimate what it leaves out, such as the
distance a slope saves where the manual corrects only the ground run. Such a figure is
``DataStatus/estimated``.

These rules go with the way a whole figure was read. A figure that no equation could be used for
is the table reader's, under the tables' rules, whichever preference was asked for.

### What an uncertainty means

A figure read by equation has the value ``Value/valueWithUncertainty(_:uncertainty:)``. The
uncertainty is **one standard deviation**, in the figure's own unit. It estimates how far the
equation typically is from the manual's figure:

- Among the printed values it is the equation's typical error at the ones nearest.
- Beyond them it grows with the distance, for a package that says how fast.
- Where a figure uses several equations, the effects of their errors are combined.

It isn't a confidence interval, and it isn't a bound:

- About a third of true values lie outside it, and some lie far outside.
- The errors don't follow a normal distribution, so twice the uncertainty holds fewer true values
  than the 95% it would if they did.
- It covers the equation only. It says nothing of the airplane's condition, the pilot's technique,
  the weather report or the manual itself.
- Nothing in the library allows for it. The runway is compared with the figure, not with the figure
  plus its uncertainty.

Don't call it a safety margin. For a margin, set a safety factor in ``PerformancePolicies``.

The uncertainty is that of the equations alone. It leaves out how far an estimated correction may be
off.

A figure looked up in a table has no uncertainty stated. That doesn't mean it is exact.

### Look closer

``EquationReading`` tells you what happened with each equation: its own
``EquationReading/uncertainty``, the inputs that were ``EquationReading/extrapolated``, and those
``EquationReading/clamped`` at a bound.

```swift
for (table, reading) in run.figure?.equations ?? [:] {
  print(table, reading.uncertainty, reading.extrapolated)
  for held in reading.clamped {
    print("  \(held.variable) read at \(held.heldAt), not \(held.value)")
  }
}
```

## Topics

### Choosing

- ``TableReaderPreference``
- ``ReadMode``

### What was read

- ``Value``
- ``Figure``
- ``EquationReading``
- ``HeldInput``
