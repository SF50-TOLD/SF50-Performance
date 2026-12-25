import Foundation

/// Searches one takeoff or landing for the highest weight or temperature it allows.
struct LimitSearch {
  private static let poundStep = 50.0
  private static let kilogramStep = 20.0
  private static let celsiusStep = 1.0
  private static let fahrenheitStep = 2.0
  private static let celsiusPerFahrenheit = 5.0 / 9

  private let calculator: PerformanceCalculator
  private let request: RunwayRequest
  private let phase: Phase

  /// The runway and the choices, which no weight or temperature changes.
  private let settlement: RunwaySettlement

  private var package: PerformancePackage { calculator.aircraft.package }

  private var choices: Choices { settlement.choices?.choices ?? request.loadout.choices }

  init(_ calculator: PerformanceCalculator, _ request: RunwayRequest, phase: Phase) {
    self.calculator = calculator
    self.request = request
    self.phase = phase
    settlement = RunwaySettlement(calculator, request, phase: phase)
  }

  /// The numbers printed for each of some inputs in what the figures checked against the runway are
  /// read from; where that takes none of them, those the package states anywhere.
  private func printedValues(of variables: [Variable]) -> [Variable: [Double]] {
    let printed = calculator.aircraft.printedValues(
      of: variables,
      for: builder(request).checkedIdentities,
      choices: choices
    )
    guard printed.values.allSatisfy(\.isEmpty) else { return printed }
    return Dictionary(
      uniqueKeysWithValues: variables.map { ($0, package.printedValues(of: $0.rawValue)) }
    )
  }

  private func builder(_ request: RunwayRequest, findsUncertainty: Bool = true) -> ReportBuilder {
    ReportBuilder(
      calculator,
      request,
      phase: phase,
      settlement: settlement,
      findsUncertainty: findsUncertainty
    )
  }

  private func verdict(_ request: RunwayRequest) -> RunwayVerdict {
    let builder = builder(request, findsUncertainty: false)
    let checked = phase == .takeoff ? builder.takeoffChecked() : builder.landingChecked()
    return RunwayVerdict(checked, request)
  }

  private func report(_ request: RunwayRequest)
    -> (questions: [ChoiceQuestion], notes: [PerformanceNote])
  {
    let builder = builder(request)
    if phase == .takeoff {
      let report = builder.takeoffReport()
      return (report.questions, report.notes)
    }
    let report = builder.landingReport()
    return (report.questions, report.notes)
  }
}

// MARK: - Weight

extension LimitSearch {
  func maximumWeight(from minimum: Measurement<UnitMass>?) -> LimitSearchResult<UnitMass> {
    let unit = package.unit(of: .weight)?.dimension as? UnitMass ?? .pounds
    let printed = printedValues(of: [.weight])[.weight] ?? []
    let structural = calculator.aircraft.limitations
      .maximum(.weight, phase: phase, choices: choices)
    let maximum = (structural?.measurement as? Measurement<Dimension>)
      .flatMap { number($0, in: unit) }
    let ceiling = [maximum, printed.max()].compactMap(\.self).min()
    let floor = minimum?.converted(to: unit).value ?? printed.min()
    let isStructural = maximum != nil && maximum == ceiling
    let searched: Set<Variable> = phase == .takeoff ? [.weight, .takeoffWeight] : [.weight]
    return search(
      from: floor,
      to: ceiling,
      by: unit == .kilograms ? Self.kilogramStep : Self.poundStep,
      unit: unit,
      top: isStructural ? (.structuralLimit, structural?.name) : (.AFMData, nil)
    ) { weight in
      var trial = request
      trial.loadout.weight = Measurement(value: weight, unit: unit)
      trial.loadout.additionalInputs = request.loadout.additionalInputs.removing(searched)
      return trial
    }
  }

  private func number<Unit: Dimension>(_ measurement: Measurement<Dimension>, in unit: Unit)
    -> Double?
  {
    guard let given = measurement.unit as? Unit else { return nil }
    return Measurement(value: measurement.value, unit: given).converted(to: unit).value
  }
}

// MARK: - Temperature

extension LimitSearch {
  private var temperatureUnit: UnitTemperature {
    let declared = package.unit(of: .temperature) ?? package.unit(of: .isaDeviation)
    return declared?.dimension as? UnitTemperature ?? .celsius
  }

  /// The standard atmosphere's temperature at the runway, in °C.
  private var standardTemperature: Double? {
    let altitude = request.conditions.pressureAltitude(elevation: request.runway.elevation)
    return try? Atmosphere.standard(
      at: altitude.converted(to: .feet).value,
      unit: "ft",
      definition: package.standardTemperature
    )
  }

  func maximumTemperature() -> LimitSearchResult<UnitTemperature> {
    let unit = temperatureUnit
    let limitations = calculator.aircraft.limitations
    let highest = limitations.maximum(.temperature, phase: phase, choices: choices)
    let lowest = limitations.minimum(.temperature, phase: phase, choices: choices)
    let printed = printedTemperatures(in: unit)
    let ceiling = highest?.measurement.flatMap { number($0, in: unit) } ?? printed.max()
    let floor = lowest?.measurement.flatMap { number($0, in: unit) } ?? printed.min()
    return search(
      from: floor,
      to: ceiling,
      by: unit == .fahrenheit ? Self.fahrenheitStep : Self.celsiusStep,
      unit: unit,
      top: highest.map { (.temperatureLimit, $0.name) } ?? (.AFMData, nil)
    ) { temperature in
      var trial = request
      trial.conditions = request.conditions.userModified(
        with: Conditions(temperature: Measurement(value: temperature, unit: unit))
      )
      trial.loadout.additionalInputs = request.loadout.additionalInputs
        .removing([.temperature, .isaDeviation])
      return trial
    }
  }

  /// The temperatures the package prints, and those its ISA deviations make at the runway.
  private func printedTemperatures(in unit: UnitTemperature) -> [Double] {
    let values = printedValues(of: [.temperature, .isaDeviation])
    let (printed, deviations) = (values[.temperature] ?? [], values[.isaDeviation] ?? [])
    guard let standard = standardTemperature else { return printed }
    let scale =
      package.unit(of: .isaDeviation)?.dimension == UnitTemperature.fahrenheit
      ? Self.celsiusPerFahrenheit : 1
    return printed
      + deviations.map { deviation in
        Measurement(value: standard + deviation * scale, unit: UnitTemperature.celsius)
          .converted(to: unit).value
      }
  }
}

// MARK: - Search

extension LimitSearch {
  /// Searches a range for the highest value whose request passes.
  ///
  /// - Parameters:
  ///   - top: What the top of the range binds where it passes.
  ///   - trying: The request for a value.
  private func search<Unit: Dimension>(
    from floor: Double?,
    to ceiling: Double?,
    by step: Double,
    unit: Unit,
    top: (constraint: BindingConstraint, name: String?),
    trying: @escaping (Double) -> RunwayRequest
  ) -> LimitSearchResult<Unit> {
    guard let floor, let ceiling else {
      let (questions, notes) = report(request)
      return LimitSearchResult(
        limit: nil,
        bindingConstraint: .AFMData,
        limitName: nil,
        range: nil,
        unit: unit,
        isNonMonotonic: false,
        reliesOnOffscaleData: false,
        statuses: [],
        questions: questions,
        notes: notes
      )
    }
    let grid = SearchGrid(from: floor, to: ceiling, by: step)
    let scan = LimitScan(values: grid.values) { verdict(trying($0)) }
    let found = Found(scan.run(), top: top)
    let (questions, notes) = report(trying(found.reported ?? floor))
    return LimitSearchResult(
      limit: found.limit.map { Measurement(value: $0, unit: unit) },
      bindingConstraint: found.constraint,
      limitName: found.name,
      range: floor <= ceiling ? floor...ceiling : nil,
      unit: unit,
      isNonMonotonic: found.isNonMonotonic,
      reliesOnOffscaleData: found.limit != nil && found.verdict?.reliesOnOffscaleData == true,
      statuses: found.verdict?.statuses ?? [],
      questions: questions,
      notes: notes
    )
  }

  /// What a scan's outcome says of the limit.
  private struct Found {
    var limit: Double?
    var constraint: BindingConstraint?
    var name: String?
    var isNonMonotonic = false

    /// The value whose report is given; nil for the bottom of the range.
    var reported: Double?

    /// The verdict on the reported value, or on the one that says why nothing works.
    var verdict: RunwayVerdict?

    init(
      _ outcome: LimitScan<RunwayVerdict>.Outcome,
      top: (constraint: BindingConstraint, name: String?)
    ) {
      switch outcome {
        case .empty: (constraint, name) = top
        case .asked(let value, let asking):
          reported = value
          verdict = asking
          name = asking.lackedInput
          constraint = name.map { _ in .AFMData }
        case .nothing(let blocking):
          verdict = blocking
          constraint = blocking.finding.binding?.constraint
          name = blocking.finding.binding?.name
        case let .limit(value, passing, binding, isNonMonotonic):
          limit = value
          reported = value
          verdict = passing
          self.isNonMonotonic = isNonMonotonic
          (constraint, name) = binding.map { ($0.constraint, $0.name) } ?? top
      }
    }
  }
}
