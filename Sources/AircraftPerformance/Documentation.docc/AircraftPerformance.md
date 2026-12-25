# ``AircraftPerformance``

Compute takeoff, landing and climb performance from the tables of an aircraft's flight manual.

## Overview

AircraftPerformance reads a *data package*: the performance tables, corrections and operating limits
of one aircraft type. It works out the figures a pilot plans with, and says beside each one where it
came from and what to watch for.

The library holds no aircraft data. You supply the packages, as <doc:SupplyingData> describes.

It is built on a few rules:

- **A missing figure is an answer.** Where a manual gives nothing, the library gives nothing and
  says why. It never fills a gap with a neighboring figure without telling you.
- **An exceeded limit is a warning.** The figure is still given, and the note beside it names the
  limit.
- **Every report speaks for itself.** Its notes say what was assumed, held, extrapolated or left
  out.

> Warning: No figure this library gives is an approved source of performance information. Check every
> one against the aircraft's own flight manual. Use the library for planning before a flight, never in
> the cockpit.

The examples in these pages use invented aircraft. None of their figures belongs to a real one.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:SupplyingData>
- <doc:ChoosingAnAirframe>

### Takeoff and landing

- <doc:RunwayReports>
- <doc:RunwayConditions>
- <doc:LimitSearches>
- ``PerformanceCalculator``
- ``RunwayRequest``
- ``Loadout``
- ``FuelQuantity``
- ``PerformancePolicies``
- ``PolicyStep``
- ``TakeoffReport``
- ``TakeoffResults``
- ``LandingReport``
- ``LandingResults``

### Climb and other phases

- <doc:Climb>
- <doc:OtherFigures>
- ``ClimbRequest``
- ``ClimbLevel``
- ``ClimbSchedule``
- ``ClimbProfile``
- ``ClimbSegmentRequest``
- ``ClimbTimeFuelDistance``

### Reading a figure

- <doc:TablesAndEquations>
- <doc:NotesAndStatuses>
- ``Value``
- ``ReportFigure``
- ``ReportAnswer``
- ``ReportField``
- ``Breakdown``
- ``PerformanceAdjustment``
- ``PerformanceNote``
- ``DataStatus``
- ``LimitWeight``

### Limits

- <doc:OperatingLimits>
- ``AircraftLimitations``
- ``OperatingLimit``
- ``LimitExceedance``
- ``LimitPolicy``
- ``LimitSearchResult``
- ``BindingConstraint``

### Data packages

- ``AircraftCatalog``
- ``AircraftTypeSummary``
- ``PerformancePackage``
- ``PerformanceDataError``
- ``ConfigurationInfo``
- ``DocumentInfo``
- ``DocumentStatus``
- ``Erratum``
- ``ConfigurationNote``
- ``ModificationInfo``
- ``EffectivityClause``
- ``SerialRange``
- ``SerialSuffix``
- ``YearRange``

### Aircraft and choices

- ``Aircraft``
- ``Airframe``
- ``Choices``
- ``ChosenValues``
- ``ResolvedChoices``
- ``ChoiceOrigin``
- ``ChoiceQuestion``
- ``AxisOptions``
- ``AxisOption``
- ``Availability``
- ``DefaultChoice``
- ``VariationInfo``
- ``VariationValueInfo``
- ``AxisKind``

### Names a package uses

- ``PackageName``
- ``AircraftTypeID``
- ``ConfigurationID``
- ``ModificationID``
- ``Identity``
- ``Phase``
- ``Axis``
- ``AxisValue``
- ``Variable``
- ``PackageUnit``
- ``AirspeedKind``

### Runway and weather

- ``AirportInput``
- ``RunwayInput``
- ``NOTAMInput``
- ``SurfaceType``
- ``Contamination``
- ``AssumedRunwayValue``
- ``RunwayConditionResolver``
- ``RunwayResolution``
- ``Obstacle``
- ``ClimbRequirement``
- ``Conditions``
- ``WeatherProviders``
- ``RunwayDesignator``
- ``RunwayOrientation``

### Single calculations

- ``Calculation``
- ``Inputs``
- ``InputRequirement``
- ``InputOrigin``
- ``EnvironmentInputs``
- ``Figure``
- ``Refusal``
- ``CompositeFigure``
- ``CompositeInfo``
- ``Contribution``
- ``StatusContribution``
- ``PrintedAssumption``
- ``HeldInput``
- ``TableReader``
- ``TableReaderPreference``
- ``EquationReading``
- ``ReadMode``

### Showing results

- ``DisplayUnits``
- ``Operation``
- ``RunwayPerformance``
- ``RunwaySnapshot``
- ``AirportPerformance``

### Atmosphere

- ``ISATemperature(at:)``
- ``isaTemperature(altitudeFt:)``
- ``standardTemperature``
- ``seaLevelStandardTempC``
- ``standardSeaLevelPressure``
- ``standardSeaLevelPressureHPa``
- ``pressureAtAltitude(seaLevelPressurePa:altitudeM:)``
- ``airDensity(pressurePa:temperatureC:)``
- ``densityAltitude(stationPressureInHg:temperatureF:)``
- ``speedOfSound(OATC:)``
- ``trueAirspeed(indicatedAirspeedKts:pressurePa:temperatureC:)``
- ``feetPerNauticalMile``
- ``feetToMeters``
- ``inHgToPa``
