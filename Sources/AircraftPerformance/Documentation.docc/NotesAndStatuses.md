# Notes and statuses

Show what a report has to say about its figures, and how good the data behind them is.

## Overview

A report's notes say everything about it that the numbers can't. Each ``PerformanceNote`` has:

- a ``PerformanceNote/code-swift.property``, a fixed name to store or to send to another program
- a ``PerformanceNote/severity-swift.property``, which is a warning or information
- the ``PerformanceNote/fields`` it is about, so you can show it beside them
- a ``PerformanceNote/message(in:)`` in plain words, in the units you ask for
- a ``PerformanceNote/kind-swift.property`` with the values behind the message

```swift
let report = calculator.takeoff(request)
let warnings = report.notes.filter { $0.severity == .warning }
let aboutRun = report.notes.filter { $0.fields.contains(.takeoffRun) }
```

Always show the warnings. Some make the difference between a figure that is safe to use and one that
isn't.

Later versions may add cases to ``PerformanceNote/Kind-swift.enum``, so prefer the code and the
message to a `switch` over every case.

```swift
for note in report.notes {
  if case .offscale(_, let inputs, _) = note.kind {
    for input in inputs {
      print("\(input.variable): \(input.value.value), nearest printed \(input.nearest.value)")
    }
  }
}
```

### There is no figure

| Code | What it means |
| --- | --- |
| `choice_required` | A choice has to be made first. The report's questions have the values |
| `missing_input` | The figure needs an input that wasn't given |
| `offscale_high`, `offscale_low` | An input lies above or below the data |
| `no_figure` | The manual gives nothing here, or nothing the package holds. The message says why |
| `no_figure_in_wind` | The manual gives the figure for still air only |
| `no_length_for_condition` | The manual doesn't give this length for the runway's condition |
| `no_climb` | The climb doesn't go up, or its figures don't describe one |

`offscale_high` and `offscale_low` also mark a figure that an equation gave beyond the printed
values.

### The figure isn't quite the one asked for

| Code | What it means |
| --- | --- |
| `input_held` | An input was read at the edge of the data, on the conservative side |
| `computed_value_held` | The same, for a value the package works out itself |
| `correction_beyond_data` | A correction was used beyond the range it is published for, or an equation where its table is blank |
| `runway_condition_not_applied` | The figure is for a dry runway, though this one isn't |
| `runway_condition_shorter_than_dry` | The manual's length for the condition is shorter than its dry one |
| `runway_condition_unchanged` | The manual's correction for the condition changes nothing here |
| `runway_condition_length_substituted` | The length is one the manual gives for the condition under another name |
| `runway_condition_not_shown` | Something you gave about the runway isn't part of the lengths |
| `assumed_runway_value` | The runway condition code was taken as the condition that the note names |
| `assumed_depth` | No depth was given, so the only one the manual has data for was used |
| `still_air_length` | The length is for calm air, as the manual gives none for this headwind |
| `level_runway_length` | The length is for a level runway, as there is no correction for this slope. It is a warning where the slope makes the distance longer |
| `gradient_from_rate` | The climb gradient was worked out from the rate of climb |
| `screen_height_assumed` | The distance was read for this height, as none was given |

### Something is over its limit

| Code | What it means |
| --- | --- |
| `limit_exceeded` and codes for each common limit | An operating limit is exceeded. <doc:OperatingLimits> lists the codes |
| `crosswind_exceeds_demonstrated` | The crosswind is stronger than the one demonstrated, which isn't a limit |
| `takeoff_run_exceeds_available` and the like | A length is longer than the runway declares |
| `weight_above_limit_weight` | The weight is above one the manual limits for the climb, field or brakes |
| `obstacle_within_takeoff_distance` | The obstacle stands before the climb begins |
| `insufficient_climb_gradient` | The climb doesn't clear the obstacle, or there is no gradient to tell |
| `does_not_meet_go_around_gradient` | The go-around doesn't meet its required gradient |
| `limit_not_checked`, `runway_not_checked` | There is nothing to judge it by. Treat it as unknown, not as met |

### What was assumed or left out

| Code | What it means |
| --- | --- |
| `pressure_altitude_from_field_elevation` | There was no altimeter setting |
| `standard_temperature_assumed` | There was no temperature |
| `level_runway_assumed` | The runway's slope isn't known |
| `steady_wind_assumed` | There was no gust to work out a gust factor from |
| `undirected_wind` | The wind has no direction, so no part of it was counted |
| `still_air_assumed` | A climb has no course or no wind |
| `vref_additive_approximate`, `vref_additive_not_applied` | How the speed you add affected the landing length |
| `rwycc_safety_factor_not_applied` | The length already carries a margin, so your factor wasn't used |
| `choice_open` | A choice wasn't made, and the figure leaves out what depends on it |
| `choice_not_used`, `input_not_used` | You gave something that no figure used |
| `configuration_note` | The manual covers something that bears on this choice or, where the note names figures, states an effect that they leave out. The message says what and where |

### How good the data is

A ``DataStatus`` says what stands behind a figure. A figure can have several, and
``ReportFigure/worstStatus`` is the one to show first. An empty set means approved data.

| Status | What it means |
| --- | --- |
| ``DataStatus/approved`` | The authority approved the data |
| ``DataStatus/advisory`` | The manufacturer publishes it for guidance, not as approved |
| ``DataStatus/approximate`` | The manual calls the value approximate |
| ``DataStatus/estimated`` | It was derived rather than printed, or read by equation where nothing is printed |
| ``DataStatus/superseded`` | It is from a page that the manual has replaced |
| ``DataStatus/unverified`` | It hasn't been checked against the manual's page yet |
| ``DataStatus/upperBound`` | The true figure may be smaller |
| ``DataStatus/lowerBound`` | The true figure may be larger |

The first six run from best to worst. The last two say only which way the figure may be off.

The notes repeat what matters: `data_not_approved` names the statuses and any manual that isn't
approved, and `value_is_bound` marks a bound.

```swift
let distance = report.results.takeoffDistance
if let status = distance.worstStatus, status != .approved {
  print("This figure is \(status.rawValue)")
}
```

## Topics

### Notes

- ``PerformanceNote``
- ``DisplayUnits``

### Statuses

- ``DataStatus``
- ``DocumentStatus``
- ``StatusContribution``
