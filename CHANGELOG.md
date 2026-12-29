# Change Log

## [3.2.0] - 2026-12-28

The library works for any airplane and holds no data. It reads *data packages* that you supply, in
place of the Cirrus SF50 and SR22 data that 2.x had built in. Almost every type that named an
aircraft, a flap setting or a table is replaced by one that a package fills in. The
[migration table](#migrating-from-2x) covers every public symbol of 2.x that is gone or changed. It
also covers what was on `main` after 2.0.1 but never in a release:
`ClimbProfile.uncoveredWeight(for:)`, `PerformanceModel.enrouteClimbUncoveredWeight`, and the types
[listed at its end](#only-on-main).

Figures change too, even where the call is a direct translation. Read
[Changed figures](#changed-figures) before you compare results.

### Added

- `AircraftCatalog`, which finds data packages in bundles or directories, and `Aircraft`, one
  airframe in one configuration of a package. An `Airframe` says which model, serial number and
  modifications it is, and `Aircraft.candidates(in:for:)` which configurations that allows
- `Aircraft.options(for:given:)`, the choices that bear on a phase, such as flaps or anti-ice, with
  what each gives and what is used where none is chosen. A choice that must be made comes back as a
  question in the report
- `PerformanceCalculator.takeoffIdentities`, `landingIdentities`, `climbProfileIdentities(of:)` and
  `timeFuelDistanceIdentities`: everything a report may show. Give them to
  `Aircraft.options(for:given:)` to offer the choices that only a limit weight, a speed or a
  go-around depends on
- `RunwayRequest` and `ClimbRequest`, which hold everything a report is computed from
- Field lengths, accelerate-stop and accelerate-go distances, approach and other speeds, limit
  weights, climb rates and go-around climbs in the reports, for aircraft whose manuals give them
- `ReportFigure`, which carries with each figure its breakdown, the reader used, how far its data
  can be relied on, the limits exceeded and the inputs held
- `Calculation`, which computes any one figure in a package, cruise and descent included, and
  `RunwayConditionResolver`, which says how a package describes a runway
- `PerformancePackage`, which says what a data package holds, and `Refusal`, the reason it gives no
  figure
- `TableReaderPreference`, whether to read the printed tables or the equations, and `ReadMode`,
  whether to interpolate in a table or read the next more conservative printed value, as many
  manuals instruct
- `DataStatus`, how far a figure's data can be relied on, and `LimitExceedance` and `LimitPolicy`,
  which operating limits it is beyond and whether that refuses it
- `PerformanceNote.code`, a name for each kind of note that doesn't change between releases
- `ClimbProfile` takes any climb schedule a package has, and tells the rate of climb as well as the
  gradient
- `EquationReading`, how an equation gave a figure, with an `uncertainty` that grows with the
  distance beyond the printed data
- Package features for what only some manuals need: `gradient-unit`, a climb gradient printed as a
  percentage; `segment-start-bounds`, no figure for a climb or descent that starts beyond a bound of
  its equation; and `reader-rules`, a correction or refusal that applies only to figures read from
  tables, or only to those read by equation
- `ConfigurationNote.isUnapplied`, for a stated effect that the figures leave out. Reports have it
  as a `configuration_note` about each of those figures
- Documentation of the whole library, as a DocC catalog

### Changed

- Reports and searches don't throw. A figure that can't be given has a `Value` that says why, and a
  note
- Exceeding an operating limit is a note beside the figure. It doesn't remove the figure. A limit
  search does stop there
- A runway condition the manual permits but has no data for gives the dry figure with a warning,
  never another condition's figure. On turf that goes for a wet runway and a runway condition code
  only. What `Contamination` can describe is unchanged
- Notes come with the report, in one order, each naming the fields it is about
- Notes and correction labels write knots as “kt”. Those that Foundation formats had “kn”
- The library reads format 3 of the data package. It refuses formats 1 and 2, and a package that
  uses a feature it doesn't know

### Removed

- All aircraft data. The package [AircraftData](https://github.com/SF50-TOLD/AircraftData) has it for
  the SF50, the SR22 and 58 other types
- The types specific to the SF50 and SR22, and the protocols for replacing the performance model or
  service

### Changed figures

These are the reasons a figure differs from 2.x for the same input.

#### The data

- Takeoff and landing tables include the standard temperature column the manuals print beside the
  fixed temperatures. Figures near and below standard temperature read from it, and can be shorter
  or longer
- Some values of VREF, takeoff climb rate and balked landing gradient are corrected.
  `DocumentInfo.errata` lists the misprints a package corrects
- The equations are refitted

#### Conditions

- `Conditions()`, the standard atmosphere, means the standard temperature *at the field*. 2.x used
  15 °C at every elevation. A temperature left `nil` means the same as in 2.x, the standard one at
  the field
- Climbs are read at pressure altitude, where 2.x used true altitude, and true airspeed allows for
  compressibility
- Between two altitudes, each is read between its own printed temperatures, so a row that one
  altitude lacks no longer blanks out the other's
- The air conditioner's correction applies to the rate of climb where the manual gives one. There is
  no gradient with it on where the manual gives no correction
- Time, fuel and distance to climb include the manual's allowance for air warmer than standard, where
  it gives one, as for the SR22. 2.x left that to the caller. If your app adds it, or tells the pilot
  to, stop: it would count twice

#### Corrections

- Corrections for wind, slope and surface are combined as the package declares. For the SF50 and
  SR22 they are added together, where 2.x multiplied them. One correction alone gives the same as
  before
- A table for a contaminated runway is entered with the corrected dry ground run
- There is no figure for a wind beyond the range a correction is published for, or for a pair of
  conditions the manual doesn't combine
- A length printed for a level runway only, or corrected for a slope one way only, is given as the
  level runway's on any other slope, with the note `level_runway_length`. It warns where the slope
  makes the distance longer, and informs where no credit is taken. Slopes under 0.05% aren't noted.
  A slope beyond those a length is corrected for has no figure

#### Runway condition codes and safety factors

- Code 6 is a dry runway: the figure is the dry one with the *dry* safety factor
- For codes 1 to 5 there is no ground run where the manual gives only a distance, and no length on
  turf where it covers only pavement. The note is `no_length_for_condition`
- On turf, code 5 is taken as wet grass where the manual has data for that, with the note
  `assumed_runway_value`. Codes 0 to 4 give no figure there. Where the manual has nothing for wet
  grass, codes 0 to 5 give the dry figure with the warning `runway_condition_not_applied`
- Your safety factor is never applied over a figure given by condition code, which already carries a
  margin. 2.x did so if the factor was passed to the call
- The contaminated safety factor applies to takeoffs too, and wherever the dry figure stands in for
  a wet or contaminated runway. 2.x used the dry factor for every takeoff. Don't set the
  contaminated factor below the dry one
- A wet turf runway gives the manual's figure for wet grass. Where the manual permits wet grass but
  has nothing for it, it gives the dry figure with the same warning, and otherwise none. Snow, slush
  and standing water on turf give no figure

#### Figures that are new

- Tables give the figure at the lightest printed weight, the lowest printed temperature or another
  edge for an input beyond it, where the package allows it. The note `input_held` gives both values.
  2.x had none for VREF and climbs
- VREF and an approach speed for the SR22, and time, fuel and distance to climb for the SF50, whose
  fuel is by weight
- Landings with the flaps up on a contaminated runway, marked as bounds

#### Figures that are gone

- Takeoffs with a flap setting the manual has no takeoff data for. 2.x ignored the setting
- Landings above the weights printed, and airports below the altitudes printed, where the package
  doesn't allow the edge to stand in
- Time, fuel and distance to climb where the top isn't above the bottom. 2.x gave zero or a negative
  figure. The note is `no_climb`
- The go-around answer for flap settings the manual gives none for. Elsewhere the answer comes from
  its own table, and doesn't depend on there being a landing distance. 2.x answered no whenever it
  had no distance

#### Equations

- An equation is read beyond the printed values only as far as its package says it still follows the
  table. On the side where performance improves, such as a light weight, it is then held there. On
  the other there is no figure. 2.x's equations ran on, and could give absurdly short distances
- A figure beyond the printed values has the status `estimated` and a note `offscale_low` or
  `offscale_high`
- An equation doesn't extrapolate a contaminant's depth
- A climb or descent that starts beyond a bound of its equation, such as an altitude below the
  lowest it describes, has no figure
- The stated uncertainty is smaller within the printed values, since corrections don't add a share
  of their own, and grows beyond them. It is one standard deviation, not a confidence interval

#### Limits

- Limits are checked the same way with either reader. 2.x checked elevation with tables only
- A demonstrated crosswind is noted as `crosswind_exceeds_demonstrated`, apart from a crosswind
  limit, and only for the flap settings the manual gives one for
- There is no tailwind limit where the manual only prints corrections up to some tailwind
- Where there is no takeoff run to compare with the runway, the takeoff distance has to fit the run
  available as well as the distance available

#### Limit searches

- A search covers the weights or temperatures that the package's limits allow, or that its tables
  print. It gives answers for aircraft that 2.x never had one for, such as landing weights of the
  SR22
- A zero-fuel weight, a fuel load, or in a temperature search a weight that is over its limit leaves
  no answer
- `bindingConstraint` names what truly stops the search, where 2.x often gave `AFMData`, and
  `limitName` names the limit

### Migrating from 2.x

Start with the aircraft and the calculator:

```swift
// 2.x
let calculator = PerformanceCalculator(
  settings: PerformanceSettings(aircraft: .sf50(.g2Plus), modelKind: .regression, safetyFactorDry: 1.25)
)
let report = try calculator.landing(
  conditions: conditions,
  configuration: Configuration(weight: weight, flapSetting: .flaps50Ice),
  runway: runway
)

// 3.2
let catalog = try AircraftCatalog(bundles: bundles)
let aircraft = try Aircraft(package: catalog.package("sf50"), configuration: "g2+")
let calculator = PerformanceCalculator(
  aircraft: aircraft,
  policies: PerformancePolicies(safetyFactorDry: 1.25),
  reader: .preferEquation
)
let report = calculator.landing(
  RunwayRequest(
    conditions: conditions,
    loadout: Loadout(weight: weight, choices: [.flaps: "50", .airframeIce: "contaminated"]),
    runway: runway
  )
)
```

The ids of packages, configurations and choices in these tables are those of the author's own
packages for the SF50 and SR22. Yours may differ. `aircraft.options(for:)` lists them.

#### Aircraft and its options

| 2.x | 3.2 |
| --- | --- |
| `Aircraft`, an enum | A struct: `Aircraft(package:configuration:airframe:equipment:)` |
| `Aircraft.sf50(_:)`, `Aircraft.sr22(_:)` | `catalog.package("sf50")`, `catalog.package("sr22")`, with a configuration from the rows below |
| `Aircraft.init(from:)` and `Codable` | Store the `AircraftTypeID`, `ConfigurationID`, `Airframe` and equipment `Choices`, which are `Codable`. An aircraft can't be decoded without its package |
| `SF50Variant.g1` | Configuration `g1` |
| `SF50Variant.g2(updatedThrustSchedule:)` | `g2` for `false`, `g2+` for `true` |
| `SF50Variant.g2Plus`, `SF50Variant.g3` | `g2+` |
| `SF50Variant.hasUpdatedThrustSchedule` | Nothing. Compare `aircraft.configuration` with `g2+` |
| `SF50Variant.init(generation:updatedThrustSchedule:)`, `SF50Variant.init(from:)` | Nothing. Map your own settings to a `ConfigurationID` |
| `SF50Generation`, with `g1`, `g2`, `g2Plus`, `g3` and `init(rawValue:)` | Nothing. The generations are no concept of the library. Keep an enum of your own with the same raw values, so that stored settings still read |
| `SR22Options`, with `hartzellPropeller`, `turbonormalized`, `init(hartzellPropeller:turbonormalized:)` and `init(from:)` | Configuration `poh`, `poh+hartzell`, `poh+tornado-alley` or `poh+hartzell+tornado-alley` |
| `Aircraft.takeoffFlapSettings`, `Aircraft.landingFlapSettings` | `aircraft.options(for: .takeoff)` and `aircraft.options(for: .landing)`: the `.flaps` axis, with what each value gives |
| `PerformanceCalculator.takeoffFlapSetting` | Nothing. Leave `.flaps` out for the package's default, or take it from the options. `report.choices?.selection[.flaps]` is the setting used |
| `Aircraft.tabulatedWeights(for:flapSetting:)` | Nothing to call. Leave `minimumWeight` out and a search starts at the least printed weight. `LimitSearchResult.range` has the weights searched |
| `Aircraft.limitations` | Same name. See `AircraftLimitations` below |

#### `FlapSetting` and `Configuration`

A flap setting is a choice on the package's `.flaps` axis, and ice is a choice of its own.

| 2.x | 3.2 |
| --- | --- |
| `FlapSetting.flapsUp` | `[.flaps: "up"]` |
| `FlapSetting.flaps50` | `[.flaps: "50"]` |
| `FlapSetting.flaps100` | `[.flaps: "100"]` |
| `FlapSetting.flapsUpIce` | `[.flaps: "up", .airframeIce: "contaminated"]` |
| `FlapSetting.flaps50Ice` | `[.flaps: "50", .airframeIce: "contaminated"]` |
| `FlapSetting.init(rawValue:)`, `FlapSetting` | `AxisValue(rawValue:)`. The values differ from the old raw values, so convert stored ones |
| `Configuration`, `Configuration.init(weight:flapSetting:iceProtection:airConditionerOn:)` | `Loadout(weight:choices:zeroFuelWeight:fuel:additionalInputs:)` |
| `Configuration.weight` | `Loadout.weight` |
| `Configuration.flapSetting` | `Loadout.choices[.flaps]` |
| `Configuration.iceProtection` | `Loadout.choices[.airframeIce]`. It chose the climb tables for an iced airframe. `.antiIce` is a separate choice |
| `Configuration.airConditionerOn` | `Loadout.choices[.airConditioner]`, `on` or `off` |

#### Capabilities and manuals

| 2.x | 3.2 |
| --- | --- |
| `Aircraft.capabilities`, `PerformanceCapability`, `PerformanceCapability.init(rawValue:)` | `aircraft.identities`, the figures its data gives, and `aircraft.options(for:)`. After a report, `unavailableFields` |
| `PerformanceCapability.vref` | `identities.contains(.landingSpeedVref)` |
| `PerformanceCapability.goAroundClimbGradient` | `identities` has `go-around/climb-gradient-met`, or `report.results.meetsGoAroundClimbGradient` has a value |
| `PerformanceCapability.balkedLandingClimb` | `identities` has `.goAroundClimbGradient` or `.goAroundClimbRate` |
| `PerformanceCapability.timeFuelDistanceToClimb` | `identities` has `.climbClimbTime`, `.climbClimbFuel` or `.climbClimbDistance` |
| `PerformanceCapability.contamination` | The options have a `.runwayContamination` axis |
| `PerformanceCapability.wetUnpavedCorrection` | The options' `.runwaySurface` axis has `wet-grass` |
| `PerformanceCapability.airConditionerCorrection` | The options have an `.airConditioner` axis |
| `PerformanceCapability.iceProtection` | The options have an `.airframeIce` or `.antiIce` axis |
| `PerformanceCapability.enrouteObstacleClimb` | `aircraft.climbSchedules()` has one whose `.climbSchedule` is `obstacle` |
| `PerformanceCapability.leanOfPeakClimb` | `aircraft.climbSchedules()` has one whose `.climbTechnique` is `lean-of-peak` |
| `Aircraft.configurationInfo()`, `AircraftConfigurationInfo` | Properties of `Aircraft`, which don't throw |
| `AircraftConfigurationInfo.aircraftTitle` | `aircraft.title` |
| `AircraftConfigurationInfo.documents`, `AircraftConfigurationInfo.Document` | `aircraft.documents`, of `DocumentInfo` |
| `Document.title`, `Document.partNumber`, `Document.revision`, `Document.errata` | Same names on `DocumentInfo` |
| `Document.isSupplement` | `DocumentInfo.kind == .supplement` |
| `AircraftConfigurationInfo.notes`, `AircraftConfigurationInfo.Note` | `aircraft.disclaimers`, which always apply, and `aircraft.notes(matching:)`, which depend on the choices. Both are of `ConfigurationNote` |
| `Note.subject`, `Note.text`, `Note.sources` | Same names on `ConfigurationNote`. `text` is optional |
| `AircraftConfigurationInfo.Erratum` | `Erratum` |
| `Erratum.table`, `Erratum.reason` | Same names. `table` is nil for a misprint in a correction |
| `Erratum.cell`, `Erratum.printed`, `Erratum.corrected` | Nothing. The values are the manual's, and stay in the package |

#### `AircraftLimitations`

Limits come from the package and can depend on the choices, so most properties are functions. Each
result is optional, nil where the manual sets no such limit.

| 2.x | 3.2 |
| --- | --- |
| `AircraftLimitations.init(maxTakeoffWeight:maxLandingWeight:maxZeroFuelWeight:maxEnrouteAltitude:maxAirportElevation:minAirportElevation:maxTakeoffElevation:maxTailwind:demonstratedCrosswind:maxFuel:minTemperature:maxTemperature:)` | Nothing. Limits can't be made up in code. Put them in a package |
| `maxTakeoffWeight`, `maxLandingWeight`, `maxZeroFuelWeight`, `maxFuel`, `maxEnrouteAltitude`, `maxAirportElevation`, `minAirportElevation` | The same names with `(choices:)`, such as `maxTakeoffWeight(choices:)`. `choices` can be left out |
| `maxTailwind` | `maxTailwind(_:choices:)`, for `.takeoff` or `.landing` |
| `minTemperature`, `maxTemperature` | `minTemperature(_:choices:)`, `maxTemperature(_:choices:)`, for `.takeoff` or `.landing` |
| `demonstratedCrosswind`, a dictionary by flap setting | `demonstratedCrosswind(choices: [.flaps: "50"])` |
| `maxCrosswind(for:)` | `demonstratedCrosswind(choices:)`, which is what it gave. `maxCrosswind(_:choices:)` is new, and is a true limit |
| `maxElevation(for:)`, `maxTakeoffElevation` | `maximum(.airportElevation, phase: .takeoff)`, or `.landing`, an `OperatingLimit` with the value, the unit and the source |

#### `PerformanceSettings` and `PerformanceModelKind`

| 2.x | 3.2 |
| --- | --- |
| `PerformanceSettings`, `PerformanceSettings.init(aircraft:modelKind:safetyFactorDry:safetyFactorContaminated:VREFAdditive:)` | The arguments of `PerformanceCalculator(aircraft:policies:reader:mode:)` |
| `PerformanceSettings.aircraft` | `PerformanceCalculator.aircraft` |
| `PerformanceSettings.modelKind` | `PerformanceCalculator.reader` |
| `PerformanceSettings.safetyFactorDry`, `safetyFactorContaminated`, `VREFAdditive` | Same names on `PerformancePolicies`, `PerformanceCalculator.policies` |
| `PerformanceSettings.VREFAdditiveKts` | `policies.VREFAdditive.converted(to: .knots).value` |
| `PerformanceSettings.landingSafetyFactor(for:)` | Nothing. The report chooses the factor. A `safety_factor` step in the breakdown shows the one applied |
| `PerformanceSettings.limitations` | `aircraft.limitations` |
| `PerformanceModelKind.tabular` | `TableReaderPreference.lookup` |
| `PerformanceModelKind.regression` | `TableReaderPreference.preferEquation`. A figure that has no equation, or that its equations have no data for, is read from the tables. `ReportFigure.figure` says which `reader` it was. `.equationOnly` never falls back |
| `PerformanceModelKind`, `PerformanceModelKind.init(rawValue:)` | `TableReaderPreference` has no raw value. Keep a stored setting of your own |

#### `PerformanceCalculator`

None of these throws in 3.2. Each takes a request, whose fields can be changed one at a time.

| 2.x | 3.2 |
| --- | --- |
| `init(settings:)`, `settings` | `init(aircraft:policies:reader:mode:)`, and the properties `aircraft`, `policies`, `reader` and `mode` |
| `takeoff(conditions:weight:runway:airConditionerOn:safetyFactor:)` | `takeoff(_:)` with a `RunwayRequest` |
| `landing(conditions:configuration:runway:safetyFactor:)` | `landing(_:)` with a `RunwayRequest` |
| `safetyFactor:` in any call | Set `calculator.policies` on a copy of the calculator. For the same factor on any runway, set both factors |
| `maxTakeoffWeight(conditions:runway:obstacle:minimumWeight:safetyFactor:)` | `maxTakeoffWeight(_:minimumWeight:)`. The obstacle is `request.obstacle`, which starts as the runway's NOTAM one. The weight in the request isn't used |
| `maxLandingWeight(conditions:runway:flapSetting:minimumWeight:safetyFactor:)` | `maxLandingWeight(_:minimumWeight:)`, with the flaps in the loadout's choices |
| `maxTakeoffTemperature(conditions:weight:runway:obstacle:safetyFactor:)` | `maxTakeoffTemperature(_:)` |
| `maxLandingTemperature(conditions:configuration:runway:safetyFactor:)` | `maxLandingTemperature(_:)` |
| `weightSearchIncrement` | Nothing. A search steps by 50 lb, or by 20 kg for a package in kilograms |
| `timeFuelDistanceToClimb(from:to:leanOfPeak:)` | `timeFuelDistanceToClimb(_:)` with a `ClimbSegmentRequest` between two `ClimbLevel`s, and `[.climbTechnique: "lean-of-peak"]` in the loadout |
| `model(conditions:configuration:runway:)` | A report, a climb profile or a `Calculation`. See the next table |
| `LimitSearchResult.bindingConstraint` | Optional: nil where the search couldn't start because `questions` are open |
| `BindingConstraint` | The old cases and raw values are unchanged. `accelerateStop`, `climbLimitWeight`, `brakeEnergyLimitWeight` and `operatingLimit` are new, so an exhaustive `switch` needs them |

#### `PerformanceModel`

`PerformanceModel`, `BasePerformanceModel` and its `init(conditions:configuration:runway:notam:)`
are gone. A model had one property for each figure. A report has them together, and a `Calculation`
computes any one.

| 2.x | 3.2 |
| --- | --- |
| `takeoffRunFt`, `takeoffDistanceFt`, `takeoffClimbGradientFtNM`, `takeoffClimbRateFtMin` | `takeoff(_:).results`: `takeoffRun`, `takeoffDistance`, `takeoffClimbGradient`, `takeoffClimbRate` |
| `landingRunFt`, `landingDistanceFt`, `VrefKts`, `meetsGoAroundClimbGradient` | `landing(_:).results`: `landingRun`, `landingDistance`, `Vref`, `meetsGoAroundClimbGradient` |
| `balkedLandingClimbGradientFtNM`, `balkedLandingClimbRateFtMin` | `landing(_:).results`: `goAroundClimbGradient`, `goAroundClimbRate` |
| `enrouteClimbGradientFtNM`, `enrouteClimbRateFtMin`, `enrouteClimbSpeedKIAS` | `climbProfile(_:)` with one level, then `levels[0].climbData(for:)`: `gradient`, `rate`, `speed`. Or `Calculation.evaluate(_:)` with `.climbClimbGradient`, `.climbClimbRate` or `.climbSpeedClimb` |
| `enrouteClimbUncoveredWeight` | The note `.offscale(_:inputs:isExtrapolated:)`. Its `OffscaleInput` for `.weight` has the aircraft's `value` and the `nearest` printed one, above and below alike. Where a table is read at its lightest weight, the note is `.inputHeld(.weight, value:heldAt:given:)` |
| `takeoffInputsOffscaleHigh`, `takeoffInputsOffscaleLow`, `landingInputsOffscaleHigh`, `landingInputsOffscaleLow` | The report's notes with the codes `offscale_high`, `offscale_low` and `input_held`, each with its `fields` |
| `pressureAltitude` | `report.pressureAltitude` |
| `conditions`, `configuration`, `runway`, `notam` | `report.request`, with `conditions`, `loadout` and `runway`, which has the NOTAM |
| `computeDistance(for:)`, `baseValue(for:)`, `adjustmentMultiplier(for:target:)`, `applyAdjustment(_:to:target:)`, `applyContamination(_:to:target:)` | Nothing to override: the package declares its corrections. `ReportFigure.breakdown` shows them |
| `DistanceTarget`, with `takeoffRun`, `takeoffDistance`, `landingRun`, `landingDistance`, `isGroundRun`, `isTotalDistance` and `isLanding` | `ReportField` for a field of a report, `Identity` for a figure of a package |

#### `PerformanceCalculationService`

| 2.x | 3.2 |
| --- | --- |
| `PerformanceCalculationService`, `DefaultPerformanceCalculationService`, `DefaultPerformanceCalculationService.shared` | `PerformanceCalculator`, a value that is cheap to make. To substitute a fake in tests, declare a protocol of your own that it conforms to |
| `calculateTakeoff(for:safetyFactor:)` | `calculator.takeoff(_:)`, with the factor in `policies` |
| `calculateLanding(for:safetyFactor:VREFAdditiveKts:)` | `calculator.landing(_:)`, with the factor and the additive in `policies` |
| `createPerformanceModel(conditions:configuration:runway:notam:kind:aircraft:)`, `createPerformanceModel(conditions:configuration:runway:notam:useRegressionModel:aircraft:)` | `PerformanceCalculator(aircraft:policies:reader:mode:)` |

#### Reports

| 2.x | 3.2 |
| --- | --- |
| `TakeoffResults.takeoffRun`, `takeoffDistance`, `takeoffClimbGradient`, `takeoffClimbRate` | Same names, each a `ReportFigure`. Its `value` is what 2.x gave |
| `LandingResults.landingRun`, `landingDistance`, `Vref` | Same names, each a `ReportFigure`. Its `value` is what 2.x gave |
| `LandingResults.meetsGoAroundClimbGradient` | A `ReportAnswer`. Its `value` is what 2.x gave. Having no value isn't the same as a no |
| `TakeoffReport.groundRunBreakdown`, `TakeoffReport.distanceBreakdown` | `results.takeoffRun.breakdown`, `results.takeoffDistance.breakdown` |
| `LandingReport.groundRunBreakdown`, `LandingReport.distanceBreakdown` | `results.landingRun.breakdown`, `results.landingDistance.breakdown` |
| `isOffscaleHigh`, `isOffscaleLow`, `inputsOffscaleHigh`, `inputsOffscaleLow` on `TakeoffReport`, `LandingReport`, `TakeoffResults` and `LandingResults` | The notes `offscale_high`, `offscale_low` and `input_held`. `ReportFigure.isOutsideData` answers for one figure |
| `RunwayPerformance.init(takeoff:)`, `RunwayPerformance.init(landing:)` | `RunwayPerformance(_:)` with either report. `groundRun` can have no value where `distance` has one. `distance` is the field length for a manual that gives that instead |
| `Value`'s `clamped` | Always nil in a `ReportFigure`. A figure read at an edge is given as a value, with the note `input_held` |

#### Breakdowns

| 2.x | 3.2 |
| --- | --- |
| `DistanceBreakdown` | `Breakdown`, which any figure can have |
| `DistanceBreakdown.baseFt` | `Breakdown.base`, in `Breakdown.unit` |
| `DistanceBreakdown.adjustments` | `Breakdown.adjustments`. The steps of a figure it starts from are in `Breakdown.components` |
| `DistanceBreakdown.init(baseFt:adjustments:)` | `Breakdown(base:unit:adjustments:components:)` |
| `PerformanceAdjustment.init(kind:multiplier:resultFt:)` | `PerformanceAdjustment(kind:identity:name:label:before:after:)` |
| `PerformanceAdjustment.resultFt` | `after`, in the breakdown's unit. `before` is new |
| `PerformanceAdjustment.multiplier` | Optional, `after` over `before`. Corrections may be added, so multipliers don't tell their order |
| `PerformanceAdjustment.kind`, an `AdjustmentKind` | A `PerformanceAdjustment.Kind`, a string enum without associated values |
| `AdjustmentKind.headwind(_:)`, `AdjustmentKind.tailwind(_:)`, `AdjustmentKind.contamination(_:)` | `headwind`, `tailwind`, `contamination`. The amounts are in `report.request` |
| `AdjustmentKind.uphillGradient(_:)`, `AdjustmentKind.downhillGradient(_:)` | `uphillSlope` (`uphill_slope`), `downhillSlope` (`downhill_slope`) |
| `AdjustmentKind.unpavedSurface`, `AdjustmentKind.wetUnpavedSurface`, `AdjustmentKind.airConditioner` | Same names (`unpaved_surface`, `wet_unpaved_surface`, `air_conditioner`) |
| `AdjustmentKind.safetyMargin(_:)` | `safetyFactor` (`safety_factor`) |
| `AdjustmentKind.VREFAdditive(_:)` | `VREFAdditive` (`vref_additive`) |
| `AdjustmentKind.localizedDescription`, `AdjustmentKind.localizedDescription(units:)` | `PerformanceAdjustment.label` |

`gradientFromRate` and `other` are new kinds, so an exhaustive `switch` needs them. `other` is any
correction of a package that has no kind of its own. Show its `label`.

#### Notes

`PerformanceNote` is a struct with a `kind`, the `fields` it is about, a `code` and a `severity`.

| 2.x | 3.2 |
| --- | --- |
| `PerformanceNotes`, with `takeoffNotes(for:inputs:)`, `landingNotes(for:inputs:)` and `inputNotes(for:inputs:)` | `report.notes` |
| `PerformanceNoteInputs`, `PerformanceNoteInputs.init(settings:configuration:runway:conditions:zeroFuelWeight:fuel:obstacle:)` | The `RunwayRequest` the report is computed from |
| `PerformanceNoteInputs.settings` | `PerformanceCalculator.policies` and `aircraft` |
| `PerformanceNoteInputs.configuration`, `zeroFuelWeight`, `fuel` | `RunwayRequest.loadout`: `weight`, `choices`, `zeroFuelWeight`, `fuel` |
| `PerformanceNoteInputs.runway`, `conditions`, `obstacle` | Same names on `RunwayRequest` |
| `PerformanceNoteSeverity`, `PerformanceNoteSeverity.init(rawValue:)` | `PerformanceNote.Severity`, a string where 2.x had a number |
| `PerformanceNoteSeverity.info`, `PerformanceNoteSeverity.warning` | Same names |
| `PerformanceNoteSeverity.<(_:_:)` | Nothing. Compare with `== .warning` |
| `PerformanceNote.severity` | A `PerformanceNote.Severity`. Severities have changed: see the codes below |
| `PerformanceNote.localizedDescription`, `PerformanceNote.localizedDescription(units:)` | `message()`, `message(in:)` |

Each case has a kind in its place:

| `PerformanceNote` in 2.x | `PerformanceNote.Kind` in 3.2 | `code` |
| --- | --- | --- |
| `offscaleHigh` | `offscale(.high, inputs:isExtrapolated:)` | `offscale_high` |
| `offscaleLow` | `inputHeld(_:value:heldAt:given:)` where a table was read at its edge, `offscale(.low, inputs:isExtrapolated:)` where an equation was read beyond it or there is no figure | `input_held`, `offscale_low` |
| `contaminationSupplemental` | `dataNotApproved(_:documents:)` where advisory data was used, `runwayConditionNotApplied(_:isOfSize:isFactored:)` where the figure is the dry one | `data_not_approved`, `runway_condition_not_applied` |
| `crosswindExceedance(crosswind:limit:)` | `crosswindAboveDemonstrated`. A true crosswind limit is a `limitExceeded` | `crosswind_exceeds_demonstrated`, `crosswind_exceeds_limit` |
| `tailwindExceedance(tailwind:limit:)` | `limitExceeded(_:)` | `tailwind_exceeds_limit` |
| `weightAboveMax(weight:limit:)` | `limitExceeded(_:)` | `weight_above_maximum` |
| `zeroFuelWeightExceeded(weight:limit:)` | `limitExceeded(_:)` | `zero_fuel_weight_above_maximum` |
| `fuelExceedsCapacity(fuel:limit:)` | `limitExceeded(_:)` | `fuel_exceeds_capacity` |
| `airportElevationAboveLimit(elevation:limit:)`, `airportElevationBelowLimit(elevation:limit:)`, `airportElevationOutsideLimits(elevation:limits:)` | `limitExceeded(_:)`, with the side in `excess` | `elevation_outside_limits` |
| `temperatureAboveLimit(temperature:limit:)`, `temperatureBelowLimit(temperature:limit:)`, `temperatureOutsideLimits(temperature:limits:)` | `limitExceeded(_:)`, with the side in `excess` | `temperature_outside_limits` |
| `takeoffRunExceedsAvailable(required:available:)`, `takeoffDistanceExceedsAvailable(required:available:)`, `landingDistanceExceedsAvailable(required:available:)` | `lengthExceedsAvailable(_:required:available:)`, whose first value says which length | `takeoff_run_exceeds_available`, `takeoff_distance_exceeds_available`, `landing_distance_exceeds_available` |
| `obstacleWithinTakeoffDistance(obstacle:)` | `obstacleWithinTakeoffDistance(height:)` | `obstacle_within_takeoff_distance` |
| `insufficientClimbGradient(required:actual:)` | `insufficientClimbGradient(required:available:)`, where `available` is nil if there is no gradient. With no takeoff distance to judge by, the note is `obstacleNotChecked(_:)` | `insufficient_climb_gradient`, `limit_not_checked` |
| `doesNotMeetGoAroundGradient` | Same name | `does_not_meet_go_around_gradient` |
| `pressureAltitudeFromFieldElevation` | `assumed(.pressureAltitudeFromFieldElevation)` | `pressure_altitude_from_field_elevation` |
| `rwyCCSafetyFactorNotApplied` | Same name | `rwycc_safety_factor_not_applied` |
| `VREFAdditiveApproximate` | Same name | `vref_additive_approximate` |

The other kinds are new. A `switch` over `PerformanceNote.Kind` has to handle all of them, or have a
`default` that shows `message()` with its `severity`. These four are easy to miss, or have an
unexpected shape:

- `offscale(_:inputs:isExtrapolated:)` lists each input beyond the data as an `OffscaleInput`: its
  `variable`, its `value`, the `nearest` printed value and, where a correction changed it, the value
  `given`. The list can be empty
- `inputHeld(_:value:heldAt:given:)` has the input's value, the edge it was read at, and the value
  given where a correction changed it
- `computedValueHeld` (`computed_value_held`) says that a value the library computed, not one you
  gave, was read at an edge
- `assumedRunwayValue(_:)` (`assumed_runway_value`) says what a condition code was taken to mean

A missing figure now has a note that says why, such as `no_figure`, `no_length_for_condition` or
`choice_required`. `runway_not_checked` is a warning that a runway length couldn't be compared,
which isn't to say that it is long enough.

#### Climb profiles

| 2.x | 3.2 |
| --- | --- |
| `ClimbProfileGenerator`, `ClimbProfileGenerator.generate(windsAloft:weightLb:aircraft:seaLevelPressureInHg:useRegressionModel:)` | `calculator.climbProfile(_:)` with a `ClimbRequest(loadout:schedules:levels:course:)` |
| `ClimbProfileGenerator.standardObservations(conditions:fieldElevation:)` | Nothing. Which air to assume is yours to decide. Build `ClimbLevel`s with a calm wind, from the field up, that carry the field's difference from standard temperature |
| `WindsAloftObservation`, `WindsAloftObservation.init(altitudeFt:temperatureC:windDirectionDeg:windSpeedKts:)` | `ClimbLevel(altitude:conditions:)` |
| `WindsAloftObservation.altitudeFt` | `ClimbLevel.altitude` |
| `WindsAloftObservation.temperatureC`, `windDirectionDeg`, `windSpeedKts` | `ClimbLevel.conditions`: `temperature`, `windDirection`, `windSpeed` |
| `ClimbProfile.init(dataPoints:seaLevelPressureInHg:uncoveredWeights:)` | `ClimbProfile(levels:questions:notes:)` |
| `ClimbProfile.seaLevelPressureInHg` | `conditions.seaLevelPressure` of each level |
| `ClimbProfile.dataPoints`, `ClimbProfile.DataPoint` | `ClimbProfile.levels`, of `ClimbProfile.Level`. Levels are filled in every 500 ft between those you give |
| `DataPoint.init(altitudeFt:outsideAirTemperatureC:windDirectionDeg:windSpeedKts:takeoff:enrouteObstacle:enrouteObstacleAntiIce:enroute:enrouteAntiIce:)` | `ClimbProfile.Level(altitude:conditions:data:)`, whose `data` is by schedule |
| `DataPoint.altitudeFt` | `Level.altitude` |
| `DataPoint.outsideAirTemperatureC`, `DataPoint.windDirectionDeg`, `DataPoint.windSpeedKts` | `Level.conditions` |
| `DataPoint.climbData(for:)` | `Level.climbData(for:)`, nil for a schedule not asked for |
| `ClimbData.init(gradientFtPerNM:indicatedAirspeedKts:)` | `ClimbData(gradient:rate:speed:trueAirspeed:)` |
| `ClimbData.gradientFtPerNM` | `ClimbData.gradient`, a `ReportFigure` |
| `ClimbData.indicatedAirspeedKts` | `ClimbData.speed`, a `ReportFigure` |
| `ClimbProfile.ProfileType` | `ClimbSchedule`. `aircraft.climbSchedules()` lists those the aircraft has |
| `ProfileType.takeoff` | `ClimbSchedule(phase: .takeoff)` |
| `ProfileType.enroute(antiIce:)` | `ClimbSchedule(choices:)` with `.climbSchedule: "normal"`, and `.airframeIce: "contaminated"` for `true` or `.antiIce: "off"` for `false` |
| `ProfileType.enrouteObstacle(antiIce:)` | `ClimbSchedule(choices:)` with `.climbSchedule: "obstacle"`, and `.antiIce: "on"` for `true` or `"off"` for `false` |
| `gradient(at:profile:)` | `gradient(at:schedule:)`, a `Value` that says why there is none, not an optional |
| `trueAirspeed(at:profile:)`, `distance(from:to:profile:)`, `altitude(after:from:profile:)`, `bandsWithoutGradient(from:to:profile:)`, `firstGradientGap(from:to:profile:)` | The same with `schedule:`, taking and giving measurements where 2.x had feet, knots and nautical miles |
| `windDirection(at:)`, `windSpeed(at:)` | Same names, taking and giving measurements |
| `uncoveredWeight(for:)`, `ClimbProfile.UncoveredWeight` | The profile's note `.offscale(_:inputs:isExtrapolated:)`: the `OffscaleInput` whose `variable` is `.weight` |
| `UncoveredWeight.aboveHeaviest(chartedLb:)` | `.offscale(.high, …)`, with the heaviest printed weight as `nearest`. There is no figure |
| `UncoveredWeight.belowLightest(chartedLb:)` | By equation, `.offscale(.low, …)`, with the lightest printed weight as `nearest`. By table, `.inputHeld(.weight, value:heldAt:given:)`, with it as `heldAt` |
| `ClimbTimeFuelDistance.time`, `ClimbTimeFuelDistance.distance` | Same names, each a `ReportFigure` |
| `ClimbTimeFuelDistance.fuel` | `fuelVolume` or `fuelMass`, whichever the manual gives |

#### Contamination and errors

| 2.x | 3.2 |
| --- | --- |
| `Contamination.shallowestTabulatedDepth`, `Contamination.deepestTabulatedDepth` | Nothing. Depths differ by aircraft. For a depth outside them, the `offscale` note's `nearest` has the edge |
| `PerformanceDataError.missingResiduals(table:)` | A `Refusal` of kind `invalidPackage`, which the figure carries |
| `PerformanceDataError.missingConfiguration(package:base:supplements:)` | A `Refusal` of kind `unknownSelection`, thrown by `Aircraft(package:configuration:airframe:equipment:)` |

`PerformanceDataError` has the new cases `notBundled`, `duplicatePackage` and
`unsupportedPackageFeatures`.

#### Only on `main`

These were on `main` after 2.0.1 but never in a release. The table is for code built from `main`. If
you come from 2.0.1, see [Added](#added) instead.

| `main` | 3.2 |
| --- | --- |
| `PerformancePackage.aircraft` | `PerformancePackage.id` |
| `PerformancePackage.configurationNames` | `PerformancePackage.configurations`, with a title and documents for each |
| `PerformancePackage.identities` | Holds `Identity` where 2.x had strings |
| `PerformancePackage.evaluate(_:inputs:choices:configuration:mode:modifiers:embodied:given:)`, `PerformancePackage.read(_:inputs:choices:configuration:mode:modifiers:embodied:given:preference:limits:)` | `Calculation(aircraft:choices:inputs:reader:mode:limits:runway:).evaluate(_:)`, which gives a `Figure` and doesn't throw. Corrections always apply. The airframe's equipment is in `Aircraft`, and `given` values are among the inputs |
| `PerformancePackage.segment(_:inputs:start:choices:configuration:mode:modifiers:embodied:given:)` | `Calculation.segment(_:from:)` |
| `Reading` | `Figure` |
| `Reading.value` | `Figure.value`, optional. `Figure.refusal` says why there is none |
| `Reading.reader`, `Reading.equations`, `Reading.exceeded`, `Reading.clampedCorrections`, `Reading.extrapolatedCorrections` | Same names on `Figure` |
| `EquationReading.rmse` | `EquationReading.uncertainty`. It equals the old error at the nearest printed values, and grows beyond them |
| `EquationReading.clamped` | An array of `HeldInput`, with the input's value and the one it was held at. It was a dictionary of sides |
| `LimitExceedance.value`, `LimitExceedance.limit`, `LimitExceedance.unit`, `LimitExceedance.side` | `LimitExceedance.excess`: `.value(_:limit:unit:side:isStrict:)`, `.selection(chosen:allowed:)` for a choice that isn't allowed, or `.undetermined(_:reason:)` |

`Refusal.Kind` has the new cases `choiceRequired`, `ineffectiveSelection` and `unselected`.

## [2.0.1] - 2026-11-08

### Fixed

- A temperature search for an aircraft whose manual sets no maximum temperature, such as the
  SR22, reports the edge of the tables (`afmData`) as what stops it, not a temperature limit

## [2.0.0] - 2026-11-08

### Added

- The Cirrus SR22 without the G3 wing, from POH 13772-001 Rev A10, as `Aircraft.sr22(_:)` with
  `SR22Options` for the Hartzell composite propeller (13772-129) and Tornado Alley
  turbonormalizing (Report 215-6) supplements, in any combination. Its corrections are stated
  against the ground roll, and the feet they add carry into the total distance
- Balked landing climb gradient and rate (`PerformanceModel.balkedLandingClimbGradientFtNM` and
  `balkedLandingClimbRateFtMin`), and `PerformanceCalculator.timeFuelDistanceToClimb(from:to:leanOfPeak:)`
- Wet unpaved runway and air conditioner corrections (`AdjustmentKind.wetUnpavedSurface`,
  `.airConditioner`, `Configuration.airConditionerOn`, and `airConditionerOn:` on `takeoff`)
- `Aircraft.tabulatedWeights(for:flapSetting:)`, the weights a manual's takeoff or landing
  ground run table covers, for starting a weight search
- One-sided limit notes (`airportElevationAboveLimit`, `temperatureBelowLimit` and so on) for
  manuals that set only one bound

### Changed

- The package, product and module are renamed `AircraftPerformance`, since the package is no
  longer SF50-only. The repository keeps its name for now
- Each aircraft's data is a Data-Extraction data package, mirrored unchanged into
  `Data/<aircraft>/` by `script/update-data`; tables resolve through the package's manifest
- The aircraft is an `Aircraft`, such as `.sf50(.g2Plus)`, wherever an `AircraftType` was taken.
  `Aircraft` and its options are `Codable`, and say which calculations they have figures for
  (`capabilities`), which flap settings they have takeoff and landing figures for, and which
  manuals the figures come from (`configurationInfo()`)
- Limitations are an `AircraftLimitations` value instead of a type conforming to `Limitations`.
  The demonstrated crosswind is looked up by flap setting. The zero fuel weight, the airport
  elevation and temperature bounds are optional, and `maxTakeoffElevation` holds a takeoff-only
  ceiling
- `PerformanceAdjustmentGenerator` and `ClimbProfileGenerator`'s SF50 climb speed constants are
  no longer public
- A regression figure's uncertainty no longer varies in its last digit from run to run

| 1.x | 2.0 |
|---|---|
| `import SF50Performance` | `import AircraftPerformance` |
| `AircraftType` | `SF50Variant`, wrapped as `Aircraft.sf50(_:)` |
| `AircraftTypeSetting` | `SF50Generation` (same raw values) |
| `AircraftType(setting:updatedThrustSchedule:)` | `SF50Variant(generation:updatedThrustSchedule:)` |
| `aircraftType:` arguments and `PerformanceSettings.aircraftType` | `aircraft:` and `.aircraft` |
| `any Limitations.Type`, `LimitationsG1`, `LimitationsG2` | `AircraftLimitations`, from `Aircraft.limitations` |
| `maxCrosswind_flaps50`, `maxCrosswind_flaps100` | `maxCrosswind(for:)`, optional |
| `maxZeroFuelWeight`, `min`/`maxAirportElevation`, `min`/`maxTemperature` | optional |

## [1.0.0] - 2026-11-04

### Added

- Takeoff, landing and climb profile performance models for the SF50 G1, G2, G2+ and G3, extracted
  from SF50 TOLD: the tabular AFM model and the regression model, with wind, slope, surface and
  contamination corrections and their breakdowns
- `PerformanceCalculator`, which takes the engine settings (aircraft type, model, safety factors
  and VREF additive) as explicit inputs
- `PerformanceNotes`, one check of a takeoff or landing against the AFM's limitations and the
  runway: weight, wind, airport elevation, temperature, available distance and obstacle clearance
- Maximum takeoff and landing weight and maximum temperature searches, each reporting the
  constraint that binds. They stop at the AFM's tailwind and temperature limits, and at its airport
  elevation limits for the tabular model. They check the runway's NOTAM obstacle when no obstacle is
  given, and `reliesOnOffscaleData` marks a limit that rests on offscale figures. The maximum
  demonstrated crosswind, which the AFM does not consider limiting, appears only as a note
- Builds and runs on Linux

### Changed

Compared with the engine in SF50 TOLD 4.0.1:

- The takeoff and landing tables are read at pressure altitude, computed from field elevation and
  the altimeter setting, rather than at field elevation. Without an altimeter setting the field
  elevation is used, and the notes say so
- The takeoff distance is over a 50 ft obstacle, as the G1 AFM states, and an obstacle's required
  climb gradient is measured from the end of the takeoff distance at 50 ft
- Each data set is read from the bundle once and shared, so building a model no longer re-reads its
  tables, and missing data throws `PerformanceDataError` rather than stopping the process
