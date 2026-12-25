import Foundation
import MeasurementKit
import RealModule

/// Computes one report: settles the choices once, then reads each field with them.
struct ReportBuilder {
  private let calculator: PerformanceCalculator
  private let request: RunwayRequest
  private let phase: Phase

  /// The configuration's identities.
  private let identities: Set<Identity>

  private let calculation: Calculation

  /// Where the inputs derived from the runway and the weather came from.
  private let origins: [Variable: InputOrigin]

  /// Why the runway can't be described to the aircraft, which is every field's refusal.
  private let runwayRefusal: Refusal?

  private let choices: ResolvedChoices?
  private let context: ReportContext

  private var aircraft: Aircraft { calculator.aircraft }
  private var package: PerformancePackage { aircraft.package }
  private var policies: PerformancePolicies { calculator.policies }

  private var pressureAltitude: Measurement<UnitLength> {
    request.conditions.pressureAltitude(elevation: request.runway.elevation)
  }

  /// The runway axes whose values nothing tells.
  private var openRunwayAxes: Set<Axis> {
    runwayRefusal == nil ? calculation.onRunway.openRunwayAxes : RunwayVocabulary.axes
  }

  /// - Parameters:
  ///   - settlement: The runway and the choices, where they are settled already.
  ///   - findsUncertainty: Whether figures have their uncertainty.
  init(
    _ calculator: PerformanceCalculator,
    _ request: RunwayRequest,
    phase: Phase,
    settlement: RunwaySettlement? = nil,
    findsUncertainty: Bool = true
  ) {
    self.calculator = calculator
    self.request = request
    self.phase = phase
    let aircraft = calculator.aircraft
    identities = aircraft.identities
    let settlement = settlement ?? RunwaySettlement(calculator, request, phase: phase)
    runwayRefusal = settlement.refusal
    choices = settlement.choices
    var loadout = request.loadout
    if let choices { loadout.choices = choices.choices.removing(RunwayVocabulary.axes) }
    let environment = EnvironmentInputs(
      runway: request.runway,
      conditions: request.conditions,
      windGust: request.windGust,
      obstacleHeight: request.obstacle?.height
    )
    origins = environment.origins
    var calculation = Calculation(
      aircraft: aircraft,
      loadout: loadout,
      environment: environment,
      reader: calculator.reader,
      mode: calculator.mode,
      limits: .warn,
      runway: settlement.runway
    )
    calculation.findsUncertainty = findsUncertainty
    self.calculation = calculation
    context = ReportContext(
      axes: aircraft.package.declaredVariations(in: aircraft.configuration.rawValue),
      variations: aircraft.package.variations(in: aircraft.configuration),
      isDownhill: calculation.inputs.number(of: .slope, in: UnitSlope.percent) ?? 0 < 0
    )
  }
}

/// How a runway is described to the aircraft, and the values chosen for a phase on it.
struct RunwaySettlement: Sendable {
  let runway: RunwayResolution?

  /// Why the runway can't be described to the aircraft.
  let refusal: Refusal?

  /// The settled values; nil while a question or a refusal stops them from being settled.
  let choices: ResolvedChoices?

  init(_ calculator: PerformanceCalculator, _ request: RunwayRequest, phase: Phase) {
    let aircraft = calculator.aircraft
    let resolution = RunwayConditionResolver().resolve(
      surface: request.runway.surfaceType,
      contamination: request.contamination,
      phase: phase,
      for: aircraft,
      given: request.loadout.choices
    )
    let runway = try? resolution.get()
    self.runway = runway
    refusal = if case .failure(let refusal) = resolution { refusal } else { nil }
    choices = runway.flatMap { runway in
      try? aircraft.choices(
        for: aircraft.principalIdentities(of: phase),
        given: request.loadout.choices.merging(runway.picks)
      )
    }
  }
}

// MARK: - Reports

extension ReportBuilder {
  func takeoffReport() -> TakeoffReport {
    let rate: ReportFigure<UnitSpeed> = field(.takeoffClimbRate)
    let results = withOtherLengths(
      TakeoffResults(
        takeoffRun: length(.takeoffRun),
        takeoffDistance: length(.takeoffDistance),
        takeoffFieldLength: length(.takeoffFieldLength),
        accelerateStopDistance: length(.accelerateStopDistance),
        accelerateGoDistance: length(.accelerateGoDistance),
        takeoffClimbGradient: gradient(.takeoffClimbGradient, from: rate),
        takeoffClimbRate: rate,
        speeds: speeds(of: [.takeoff]),
        limitWeights: limitWeights(),
        otherLengths: []
      )
    )
    let questions = questions(results.questions)
    let (requirement, compared) = RunwayChecks(request: request).check(
      CheckedFigures(
        run: results.takeoffRun,
        governing: results.governingLength,
        accelerateStop: results.accelerateStopDistance,
        limitWeights: results.limitWeights,
        climb: climb(of: results.governingLength, results.takeoffClimbGradient)
      )
    )
    return TakeoffReport(
      request: request,
      results: results,
      choices: choices,
      questions: questions,
      notes: notes(of: results.reported, asking: questions, compared: compared),
      climbRequirement: requirement,
      unavailableFields: unavailable(results.fields),
      pressureAltitude: pressureAltitude
    )
  }

  func landingReport() -> LandingReport {
    let Vref: ReportFigure<UnitSpeed> = field(.Vref)
    let rate: ReportFigure<UnitSpeed> = field(.goAroundClimbRate)
    let landingLength = { (field: ReportField) in landingLength(field, over: Vref) }
    let results = withOtherLengths(
      LandingResults(
        Vref: adding(policies.VREFAdditive, to: Vref),
        approachSpeed: field(.approachSpeed),
        landingRun: landingLength(.landingRun),
        landingDistance: landingLength(.landingDistance),
        landingFieldLength: landingLength(.landingFieldLength),
        meetsGoAroundClimbGradient: goAroundAnswer(),
        goAroundClimbGradient: gradient(.goAroundClimbGradient, from: rate),
        goAroundClimbRate: rate,
        speeds: speeds(of: [.landing, .goAround]),
        limitWeights: limitWeights(),
        otherLengths: []
      )
    )
    let asked =
      results.questions
      + [context.question(of: results.meetsGoAroundClimbGradient)]
      .compactMap(\.self)
    let answered = questions(asked)
    let (_, compared) = RunwayChecks(request: request).check(
      CheckedFigures(
        run: results.landingRun,
        governing: results.governingLength,
        limitWeights: results.limitWeights,
        goAround: results.meetsGoAroundClimbGradient
      )
    )
    return LandingReport(
      request: request,
      results: results,
      choices: choices,
      questions: answered,
      notes: notes(
        of: results.reported + [answer(of: results.meetsGoAroundClimbGradient)],
        asking: answered,
        compared: compared
      ),
      unavailableFields: unavailable(
        results.fields
          + [(.meetsGoAroundClimbGradient, results.meetsGoAroundClimbGradient.figure != nil)]
      ),
      pressureAltitude: pressureAltitude
    )
  }

  private func notes(
    of figures: [any ReportedFigure],
    asking questions: [ChoiceQuestion],
    compared: [PerformanceNote]
  ) -> [PerformanceNote] {
    let raising = ReportNotes(
      aircraft: aircraft,
      policies: policies,
      loadout: request.loadout,
      inputs: calculation.inputs,
      origins: origins,
      runway: calculation.runway
    )
    return PerformanceNote.merged(
      raising.notes(asking: questions, choices: choices) + raising.notes(of: figures) + compared
        + demonstratedCrosswind()
    )
  }

  /// The wind across the runway where it is above the one demonstrated, which bounds no figure, or
  /// that it can't be compared for want of the runway.
  private func demonstratedCrosswind() -> [PerformanceNote] {
    guard !aircraft.limitations.demonstratedCrosswindDepends(on: openRunwayAxes) else {
      return [
        PerformanceNote(
          .limitNotChecked(
            name: AircraftLimitations.demonstratedCrosswindName,
            reason: LimitExceedance.openRunwayReason
          )
        )
      ]
    }
    let crosswind = Measurement(
      value: calculation.inputs.windComponents().crosswind,
      unit: UnitSpeed.knots
    )
    let chosen = choices?.choices ?? request.loadout.choices
    guard let demonstrated = aircraft.limitations.demonstratedCrosswind(choices: chosen),
      crosswind > demonstrated
    else { return [] }
    return [
      PerformanceNote(.crosswindAboveDemonstrated(crosswind: crosswind, demonstrated: demonstrated))
    ]
  }

  /// A yes-or-no answer as a field its notes can be raised from.
  private func answer(of answer: ReportAnswer) -> ReportFigure<Dimension> {
    ReportFigure(
      field: answer.field,
      identity: answer.identity ?? .goAroundClimbGradient,
      figure: answer.figure,
      context: context
    )
  }

  /// The height a takeoff length clears: the least its tables fix, or the one they were read for.
  private func screen(of length: ReportFigure<UnitLength>) -> Measurement<UnitLength>? {
    let tables = length.figures.reduce(into: Set<String>()) { $0.formUnion($1.tables) }
    if let fixed = package.screenHeight(among: tables) { return fixed }
    if let assumed = length.assumedScreen { return assumed }
    guard let input = greatestScreen(of: length.identity),
      let given = calculation.inputs.number(of: input.variable, in: input.height.unit)
    else { return nil }
    return Measurement(value: given, unit: input.height.unit)
  }

  private func questions(_ asked: [ChoiceQuestion]) -> [ChoiceQuestion] {
    ChoiceQuestion.merged(asked, in: context)
  }

  private func unavailable(_ fields: [(ReportField, Bool)]) -> [ReportField] {
    let missing = Set(fields.filter { !$0.1 }.map(\.0))
    return ReportField.allCases.filter(missing.contains)
  }
}

// MARK: - Checked figures

extension ReportBuilder {
  /// What the figures checked against the runway are read from.
  var checkedIdentities: Set<Identity> {
    let distance =
      phase == .takeoff ? Identity.takeoffDistanceOverObstacle : .landingDistanceOverObstacle
    let fieldLength = phase == .takeoff ? Identity.takeoffFieldLength : .landingFieldLength
    let governing = identities.contains(distance) ? distance : fieldLength
    let checked: Set<Identity> =
      phase == .takeoff
      ? [.takeoffGroundRoll, governing, .takeoffAccelerateStopDistance]
      : [.landingGroundRoll, governing]
    return checked.intersection(identities)
      .union(checked.flatMap { calculator.conditionLengths.candidates[$0] ?? [] })
      .union(identities.filter(isLimitWeight))
      .union(phase == .landing ? goAroundIdentities : climbIdentities)
  }

  /// The identities that say whether a go-around meets its climb gradient.
  private var goAroundIdentities: Set<Identity> {
    identities.filter { $0.phase == .goAround && package.yesOrNo.contains($0.rawValue) }
  }

  /// What the climb over an obstacle is read from, where there is one.
  private var climbIdentities: Set<Identity> {
    guard request.obstacle != nil else { return [] }
    let gradient: Set<Identity> =
      identities.contains(.takeoffClimbGradient)
      ? [.takeoffClimbGradient] : [.takeoffClimbRate, Identity(.takeoff, "speed-climb")]
    return gradient.intersection(identities)
  }

  /// The figures of a takeoff that are checked against the runway, and no others.
  func takeoffChecked() -> CheckedFigures {
    let distance = length(.takeoffDistance)
    let governing = distance.figure != nil ? distance : length(.takeoffFieldLength)
    let gradient = request.obstacle.map { _ in
      self.gradient(.takeoffClimbGradient, from: field(.takeoffClimbRate))
    }
    return CheckedFigures(
      run: length(.takeoffRun),
      governing: governing,
      accelerateStop: length(.accelerateStopDistance),
      limitWeights: limitWeights(),
      climb: gradient.map { climb(of: governing, $0) }
    )
  }

  /// The figures of a landing that are checked against the runway, and no others.
  func landingChecked() -> CheckedFigures {
    let Vref: ReportFigure<UnitSpeed> = field(.Vref)
    let distance = landingLength(.landingDistance, over: Vref)
    let governing =
      distance.figure != nil ? distance : landingLength(.landingFieldLength, over: Vref)
    return CheckedFigures(
      run: landingLength(.landingRun, over: Vref),
      governing: governing,
      limitWeights: limitWeights(),
      goAround: goAroundAnswer()
    )
  }

  private func climb(
    of length: ReportFigure<UnitLength>,
    _ gradient: ReportFigure<UnitSlope>
  ) -> CheckedFigures.Climb {
    CheckedFigures.Climb(gradient: gradient, screen: screen(of: length))
  }

  private func landingLength(_ field: ReportField, over Vref: ReportFigure<UnitSpeed>)
    -> ReportFigure<UnitLength>
  {
    length(
      field,
      over: Vref,
      landingFieldLengthGoverns: !identities.contains(.landingDistanceOverObstacle)
    )
  }
}

// MARK: - Figures

extension ReportBuilder {
  /// The figure of an identity, read with `calculation`, or the runway's refusal.
  private func figure(_ identity: Identity, _ calculation: Calculation) -> Figure {
    calculation.evaluate(identity, unless: runwayRefusal)
  }

  private func reportFigure<UnitType: Dimension>(
    _ field: ReportField,
    _ identity: Identity,
    _ calculation: Calculation
  ) -> ReportFigure<UnitType> {
    ReportFigure(
      field: field,
      identity: identity,
      figure: figure(identity, calculation),
      of: calculation,
      context: context
    )
  }

  private func gradient(_ field: ReportField, from rate: ReportFigure<UnitSpeed>)
    -> ReportFigure<UnitSlope>
  {
    guard let identity = field.identity else {
      preconditionFailure("\(field.rawValue) is no phase's gradient")
    }
    let reader = FieldReader(
      calculation: calculation,
      identities: identities,
      context: context,
      refusal: runwayRefusal
    )
    return reader.gradient(
      field,
      identity,
      from: rate,
      derives: policies.derivesGradientFromRate
    )
  }

  /// A field that reads one identity, without a figure where the aircraft doesn't define it.
  private func field<UnitType: Dimension>(_ field: ReportField) -> ReportFigure<UnitType> {
    guard let identity = field.identity else {
      preconditionFailure("\(field.rawValue) reads no identity of its own")
    }
    guard identities.contains(identity) else {
      return ReportFigure(field: field, identity: identity, figure: nil, context: context)
    }
    return reportFigure(field, identity, calculation)
  }

  private func speeds(of phases: [Phase]) -> [ReportFigure<UnitSpeed>] {
    let shown = [ReportField.Vref, .approachSpeed].compactMap(\.identity)
    return identities.sorted()
      .filter { identity in
        identity.phase.map(phases.contains) == true
          && identity.quantity?.hasPrefix("speed-") == true
          && !shown.contains(identity)
      }
      .map { reportFigure(.speeds, $0, calculation) }
  }

  private func limitWeights() -> [LimitWeight] {
    let calculation = givingRunwayLength()
    return identities.sorted()
      .filter { isLimitWeight($0) }
      .map { identity in
        let figure: ReportFigure<UnitMass> = reportFigure(.limitWeights, identity, calculation)
        return LimitWeight(figure: figure, standing: standing(of: figure))
      }
  }

  private func isLimitWeight(_ identity: Identity) -> Bool {
    guard identity.phase == phase, let quantity = identity.quantity,
      quantity == "maximum-weight" || quantity.hasSuffix("limit-weight")
    else { return false }
    return package.identityUnit(identity.rawValue).map(PackageUnit.init(rawValue:))?.dimension
      is UnitMass
  }

  private func standing(of weight: ReportFigure<UnitMass>) -> LimitWeight.Standing {
    if weight.figure?.isUnlimited == true { return .noLimit }
    return weight.number.nominal == nil ? .unavailable : .limits
  }

  /// The calculation with the runway's length available, which limit weights are read by.
  private func givingRunwayLength() -> Calculation {
    let runway = request.runway
    let available =
      phase == .takeoff
      ? min(runway.availableTakeoffRun, runway.availableTakeoffDistance)
      : runway.availableLandingDistance
    var copy = calculation
    if copy.inputs[.runwayLength] == nil { copy.inputs.set(.runwayLength, available) }
    return copy
  }

  private func goAroundAnswer() -> ReportAnswer {
    let answering = goAroundIdentities
    guard answering.count == 1, let identity = answering.first else {
      return ReportAnswer(
        field: .meetsGoAroundClimbGradient,
        identity: nil,
        value: .notAvailable,
        figure: nil,
        isPublished: false
      )
    }
    let figure = figure(identity, calculation)
    let value = Value(figure: figure, uncertainty: 0).flatMap { Value.value($0 == 1) }
    return ReportAnswer(
      field: .meetsGoAroundClimbGradient,
      identity: identity,
      value: value,
      figure: figure,
      isPublished: figure.refusal == nil || isPublished(identity, figure.choices)
    )
  }

  /// Whether the package has data for an identity under the values chosen, whatever the inputs.
  private func isPublished(_ identity: Identity, _ settled: ResolvedChoices?) -> Bool {
    let chosen = settled?.choices ?? choices?.choices ?? request.loadout.choices
    return aircraft.dataflow().hasData(
      identity.rawValue,
      aircraft.equipment.merging(chosen).evaluatorChoices
    )
  }
}

extension ReportContext {
  func question(of answer: ReportAnswer) -> ChoiceQuestion? {
    question(asked: answer.figure?.refusal, of: answer.field)
  }
}

// MARK: - Lengths

extension ReportBuilder {
  /// A takeoff length, or the condition's length in its place, with the safety factor.
  private func length(_ field: ReportField) -> ReportFigure<UnitLength> {
    factored(principal(field))
  }

  /// A landing length, or the condition's length in its place, with the approach additive and then
  /// the safety factor.
  private func length(
    _ field: ReportField,
    over Vref: ReportFigure<UnitSpeed>,
    landingFieldLengthGoverns: Bool
  ) -> ReportFigure<UnitLength> {
    var length = principal(field)
    if field.isFactoredLength(landingFieldLengthGoverns: landingFieldLengthGoverns) {
      lengthen(&length, over: Vref)
    }
    return factored(length, landingFieldLengthGoverns: landingFieldLengthGoverns)
  }

  private func factored(
    _ length: ReportFigure<UnitLength>,
    landingFieldLengthGoverns: Bool = false
  ) -> ReportFigure<UnitLength> {
    guard length.field.isFactoredLength(landingFieldLengthGoverns: landingFieldLengthGoverns),
      let figure = length.figure
    else { return length }
    var factored = length
    factored.carriesOwnMargin = figure.refusal == nil && readsConditionCode(figure)
    guard
      let factor = policies.safetyFactor(
        readsConditionCode: factored.carriesOwnMargin,
        isMarked: figure.runwayCondition != nil,
        contamination: request.contamination
      ),
      factor != 1
    else { return factored }
    factored.apply(.safetyFactor, factor: factor) { $0 * factor }
    return factored
  }

  /// Whether a figure is the package's for the runway's condition code, other than a dry runway's.
  private func readsConditionCode(_ figure: Figure) -> Bool {
    package.unit(of: .rwycc) != nil && calculation.runway?.condition?.rwyCC != nil
      && !figure.unreadInputs.contains(.rwycc)
  }

  /// Lengthens a landing for the speed flown above the reference speed: by twice the share of it
  /// that is added. A runway condition that isn't in the reference speed is no fault of the length.
  private func lengthen(
    _ length: inout ReportFigure<UnitLength>,
    over Vref: ReportFigure<UnitSpeed>
  ) {
    guard request.additive(policies) > 0 else { return }
    guard case .value(let speed) = knots(Vref), speed > 0, let VrefFigure = Vref.figure else {
      length.lacksSpeedForAdditive = length.measurement != nil
      return
    }
    let factor = 1 + 2 * request.additive(policies) / speed
    length.apply(.VREFAdditive, factor: factor, resting: [VrefFigure.unmarked()]) { $0 * factor }
  }

  private func knots(_ speed: ReportFigure<UnitSpeed>) -> Value<Double> {
    switch speed.value {
      case .value(let value), .valueWithUncertainty(let value, _):
        .value(value.converted(to: .knots).value)
      default: .notAvailable
    }
  }

  /// The reference speed as flown, with the additive.
  private func adding(_ additive: Measurement<UnitSpeed>, to Vref: ReportFigure<UnitSpeed>)
    -> ReportFigure<UnitSpeed>
  {
    guard additive.value > 0, let unit = Vref.unit else { return Vref }
    var flown = Vref
    flown.apply(.VREFAdditive, factor: nil) { $0 + additive.converted(to: unit).value }
    return flown
  }

  /// A principal length as the package gives it, or the condition's own in its place, or none where
  /// the dry one can't stand in for it.
  private func principal(_ field: ReportField) -> ReportFigure<UnitLength> {
    let length: ReportFigure<UnitLength> = assumingScreen(field)
    return substitute(for: length) ?? refusingDry(length)
  }

  /// A field that reads one length, as ``lengthFigure(_:_:_:)`` reads it.
  private func lengthField(_ field: ReportField) -> ReportFigure<UnitLength> {
    guard let identity = field.identity, identities.contains(identity) else {
      return self.field(field)
    }
    return lengthFigure(field, identity, calculation)
  }

  /// A field whose tables take the height the distance clears as an input, read for the greatest
  /// height they print, unless the loadout gives one.
  private func assumingScreen(_ field: ReportField) -> ReportFigure<UnitLength> {
    guard let identity = field.identity, identities.contains(identity),
      let screen = greatestScreen(of: identity),
      request.loadout.additionalInputs[screen.variable] == nil
    else { return lengthField(field) }
    var assuming = calculation
    assuming.inputs.set(screen.variable, screen.height)
    var length = lengthFigure(field, identity, assuming)
    length.assumedScreen = screen.height
    return length
  }

  private func greatestScreen(of identity: Identity)
    -> (variable: Variable, height: Measurement<UnitLength>)?
  {
    let tables = aircraft.dataflow().tables[identity.rawValue] ?? []
    let screens = tables.compactMap { table -> (Variable, Measurement<UnitLength>)? in
      guard case let .input(name, unit) = table.screen,
        let column = table.inputs.firstIndex(of: name),
        let greatest = table.printedColumns()[column].max()
      else { return nil }
      return (Variable(rawValue: name), Measurement(value: greatest, unit: unit))
    }
    return screens.max { $0.1 < $1.1 }
  }
}

// MARK: - The condition's own length

extension ReportBuilder {
  /// The length the package gives for the runway's condition under another name, where the
  /// principal one isn't for the condition: one that asks a choice, else one that only lacks an
  /// input, else the longest that is for the condition and longer than the dry principal length.
  private func substitute(for length: ReportFigure<UnitLength>) -> ReportFigure<UnitLength>? {
    guard runwayRefusal == nil, calculation.runway?.condition != nil,
      let figure = length.figure,
      lacksCondition(figure) || figure.refusal?.kind == .unextractedSelection
    else { return nil }
    let candidates = candidateLengths(of: length.field, for: length.identity)
      .filter { !takesCode || calculator.conditionLengths.readingCode.contains($0.identity) }
    if let asking = candidates.first(where: { $0.question != nil }) { return asking }
    guard let dry = dryLength(beside: length, figure) else { return nil }
    if let lacking = candidates.first(where: { onlyLacksInput($0, longerThan: dry) }) {
      return lacking.exceeding(figure.exceeded)
    }
    let longer = candidates.compactMap { candidate in
      lengthInMeters(candidate).flatMap { isLonger($0, than: dry) ? (candidate, $0) : nil }
    }
    guard let longest = longer.max(by: { $0.1 < $1.1 })?.0 else { return nil }
    return length.substituting(longest, resting: [figure.unmarked()])
  }

  private func lacksCondition(_ figure: Figure) -> Bool {
    if case .runwayConditionNotApplied = figure.runwayCondition { return true }
    return switch figure.refusal?.kind {
      case .noData, .unsupportedSelection: true
      default: false
    }
  }

  private func candidateLengths(of field: ReportField, for principal: Identity)
    -> [ReportFigure<UnitLength>]
  {
    (calculator.conditionLengths.candidates[principal] ?? [])
      .map { lengthFigure(field, $0, calculation) }
  }

  private func dryLength(beside length: ReportFigure<UnitLength>, _ figure: Figure) -> Double? {
    let read = length.isStillAir ? stillAir(of: calculation) ?? calculation : calculation
    guard let runway = read.runway else { return nil }
    return read.dryComputation(beside: figure, runway, from: nil).figure.meters
  }

  /// Whether a length refused for want of an input would take the principal one's place at some value
  /// the package prints for that input.
  private func onlyLacksInput(_ length: ReportFigure<UnitLength>, longerThan dry: Double) -> Bool {
    onlyLacksInput(length, calculation, longerThan: dry)
  }

  private func onlyLacksInput(
    _ length: ReportFigure<UnitLength>,
    _ calculation: Calculation,
    longerThan dry: Double
  ) -> Bool {
    guard let name = length.figure?.refusal?.missingInput else { return false }
    let input = Variable(rawValue: name)
    guard calculation.inputs[input] == nil else { return false }
    let unit = package.dimension(of: input)
    return package.printedValues(of: name).contains { printed in
      var given = calculation
      if let unit {
        given.inputs.set(input, Measurement(value: printed, unit: unit))
      } else {
        given.inputs.set(input, number: printed)
      }
      let found = lengthFigure(length.field, length.identity, given)
      return lengthInMeters(found).map { isLonger($0, than: dry) }
        ?? onlyLacksInput(found, given, longerThan: dry)
    }
  }

  /// A candidate's length, where its figure is for the runway's condition.
  private func lengthInMeters(_ candidate: ReportFigure<UnitLength>) -> Double? {
    guard candidate.runwayCondition.isEmpty else { return nil }
    return candidate.figure?.meters
  }

  private func isLonger(_ length: Double, than dry: Double) -> Bool {
    length > dry && !length.isApproximatelyEqual(to: dry, relativeTolerance: 1e-9)
  }

  /// The results with every condition length not already shown that has a value or a question. One
  /// whose value can't stand in for the runway's condition is listed without it.
  private func withOtherLengths<Results: LengthResults>(_ results: Results) -> Results {
    let shown = Set(results.lengths.map(\.identity))
    let lengths = phase.principalIdentities.flatMap { principal in
      candidateLengths(of: .otherLengths, for: principal)
    }
    let others = lengths.filter { length in
      !shown.contains(length.identity)
        && (length.number.nominal != nil || length.question != nil)
    }
    return results.with(otherLengths: others.map(refusingDry))
  }
}

// MARK: - No dry length

extension ReportBuilder {
  /// Whether the runway's condition is a code that lengths of this phase are given by.
  private var takesCode: Bool {
    calculation.runway?.condition?.rwyCC != nil
      && calculator.conditionLengths.phasesReadingCode.contains(phase)
  }

  /// A length, or none where it isn't for the runway's condition and the dry one can't stand in for
  /// it.
  private func refusingDry(_ length: ReportFigure<UnitLength>) -> ReportFigure<UnitLength> {
    guard runwayRefusal == nil, let condition = calculation.runway?.condition,
      let figure = length.figure
    else { return length }
    let isWithoutCondition =
      lacksCondition(figure) || calculation.runway?.leavesCodeOnGrassOut == true
    if isWithoutCondition, let limit = figure.exceeded.first(where: \.isOfRunwaySelection) {
      return length.refused(.prohibited(limit: limit.name), on: condition)
    }
    if takesCode && !isByCode(length, figure) {
      return length.refused(.notByConditionCode, on: condition)
    }
    return length
  }

  /// Whether a length is given by the runway condition code. One that has no value counts where it,
  /// or a length that may take its place, is read by the code and isn't refused for want of data.
  private func isByCode(_ length: ReportFigure<UnitLength>, _ figure: Figure) -> Bool {
    guard figure.refusal != nil else {
      return switch figure.runwayCondition {
        case .runwayConditionNotApplied: false
        case .runwayConditionShorterThanDry, .runwayConditionUnchanged: true
        case nil: readsConditionCode(figure)
      }
    }
    return ([length] + candidateLengths(of: length.field, for: length.identity)).contains {
      calculator.conditionLengths.readingCode.contains($0.identity)
        && $0.figure?.refusal?.isWithoutData != true
    }
  }
}

// MARK: - Still air

extension ReportBuilder {
  /// Whether the package declares that performance worsens with less headwind and more tailwind.
  private var isHeadwindSafe: Bool {
    package.variables[Variable.headwind.rawValue]?.worse == .lower
      && package.variables[Variable.tailwind.rawValue]?.worse == .higher
  }

  /// A length as a calculation gives it, or where the package gives one only in still air: the
  /// still-air one in a headwind, where the package says a headwind is the safe side of the wind,
  /// else none, noted as refused for the wind.
  private func lengthFigure(_ field: ReportField, _ identity: Identity, _ read: Calculation)
    -> ReportFigure<UnitLength>
  {
    var length: ReportFigure<UnitLength> = reportFigure(field, identity, read)
    guard runwayRefusal == nil, length.figure?.refusal?.kind == .noData,
      let calm = stillAir(of: read)
    else { return length }
    let still = calm.evaluate(identity, judgingLimitsAt: read)
    guard still.refusal == nil else { return length }
    let isHeadwind = read.inputs.windComponents().headwind > 0
    guard isHeadwind && isHeadwindSafe else {
      length.windRefusal = isHeadwind ? .headwind : .tailwind
      return length
    }
    var shown = ReportFigure<UnitLength>(
      field: field,
      identity: identity,
      figure: still,
      of: calm,
      context: context
    )
    shown.isStillAir = true
    return shown
  }

  /// A calculation without wind along the runway, or nil where it has none to take away.
  private func stillAir(of read: Calculation) -> Calculation? {
    let wind = read.inputs.windComponents()
    guard wind.headwind != 0 else { return nil }
    var calm = Inputs()
    for variable in [Variable.headwind, .tailwind] {
      calm.set(variable, Measurement(value: 0, unit: UnitSpeed.knots))
    }
    calm.set(.crosswind, Measurement(value: wind.crosswind, unit: UnitSpeed.knots))
    var still = read
    still.inputs = read.inputs.merging(calm)
    return still
  }
}

extension RunwayRequest {
  /// The speed flown above the reference speed, in knots.
  fileprivate func additive(_ policies: PerformancePolicies) -> Double {
    policies.VREFAdditive.converted(to: .knots).value
  }
}

extension Figure {
  fileprivate var meters: Double? {
    guard let length = measurement?.unit as? UnitLength, let value else { return nil }
    return Measurement(value: value, unit: length).converted(to: .meters).value
  }

  fileprivate func unmarked() -> Self {
    var figure = self
    figure.runwayCondition = nil
    return figure
  }
}

extension Inputs {
  /// A measurement given for a variable, as a number of a unit.
  func number<Unit: Dimension>(of variable: Variable, in unit: Unit) -> Double? {
    guard case .measurement(let measurement) = self[variable],
      let given = measurement.unit as? Unit
    else { return nil }
    return Measurement(value: measurement.value, unit: given).converted(to: unit).value
  }

  /// The wind along and across the runway in knots, the headwind negative from behind, however the
  /// wind is given. Where nothing says, there is none.
  fileprivate func windComponents() -> (headwind: Double, crosswind: Double) {
    let knots = { (variable: Variable) in number(of: variable, in: UnitSpeed.knots) }
    if let speed = knots(.windSpeed),
      let from = number(of: .windDirection, in: UnitAngle.degrees),
      let heading = number(of: .runwayHeading, in: UnitAngle.degrees)
    {
      let angle = Wind.relativeAngle(direction: from, heading: heading)
      guard let wind = try? Wind.components(speed: speed, angle: angle) else { return (0, 0) }
      return (wind.headwind - wind.tailwind, wind.crosswind)
    }
    return ((knots(.headwind) ?? 0) - (knots(.tailwind) ?? 0), knots(.crosswind) ?? 0)
  }
}

// MARK: - Results

/// A report's results, by their fields.
private protocol LengthResults {
  var lengths: [ReportFigure<UnitLength>] { get }

  func with(otherLengths: [ReportFigure<UnitLength>]) -> Self
}

extension TakeoffResults: LengthResults {
  fileprivate var reported: [any ReportedFigure] {
    (lengths + otherLengths) as [any ReportedFigure]
      + [takeoffClimbGradient, takeoffClimbRate] as [any ReportedFigure]
      + speeds as [any ReportedFigure] + limitWeights.map(\.figure) as [any ReportedFigure]
  }

  fileprivate var lengths: [ReportFigure<UnitLength>] {
    [
      takeoffRun, takeoffDistance, takeoffFieldLength, accelerateStopDistance, accelerateGoDistance
    ]
  }

  /// Every question of a figure.
  fileprivate var questions: [ChoiceQuestion] {
    (lengths + otherLengths).compactMap(\.question)
      + [takeoffClimbGradient.question, takeoffClimbRate.question].compactMap(\.self)
      + speeds.compactMap(\.question) + limitWeights.compactMap(\.figure.question)
  }

  /// Each single field, with whether the aircraft defines it.
  fileprivate var fields: [(ReportField, Bool)] {
    lengths.map { ($0.field, $0.figure != nil) }
      + [
        (takeoffClimbGradient.field, takeoffClimbGradient.isDefined),
        (takeoffClimbRate.field, takeoffClimbRate.isDefined)
      ]
  }

  fileprivate func with(otherLengths: [ReportFigure<UnitLength>]) -> Self {
    Self(
      takeoffRun: takeoffRun,
      takeoffDistance: takeoffDistance,
      takeoffFieldLength: takeoffFieldLength,
      accelerateStopDistance: accelerateStopDistance,
      accelerateGoDistance: accelerateGoDistance,
      takeoffClimbGradient: takeoffClimbGradient,
      takeoffClimbRate: takeoffClimbRate,
      speeds: speeds,
      limitWeights: limitWeights,
      otherLengths: otherLengths
    )
  }
}

extension LandingResults: LengthResults {
  fileprivate var reported: [any ReportedFigure] {
    (lengths + otherLengths) as [any ReportedFigure]
      + [Vref, approachSpeed, goAroundClimbRate] as [any ReportedFigure]
      + [goAroundClimbGradient] as [any ReportedFigure] + speeds as [any ReportedFigure]
      + limitWeights.map(\.figure) as [any ReportedFigure]
  }

  fileprivate var lengths: [ReportFigure<UnitLength>] {
    [landingRun, landingDistance, landingFieldLength]
  }

  /// Every question of a figure.
  fileprivate var questions: [ChoiceQuestion] {
    (lengths + otherLengths).compactMap(\.question)
      + [Vref, approachSpeed, goAroundClimbRate].compactMap(\.question)
      + [goAroundClimbGradient.question].compactMap(\.self)
      + speeds.compactMap(\.question) + limitWeights.compactMap(\.figure.question)
  }

  /// Each single field, with whether the aircraft defines it.
  fileprivate var fields: [(ReportField, Bool)] {
    lengths.map { ($0.field, $0.figure != nil) }
      + [Vref, approachSpeed, goAroundClimbRate].map { ($0.field, $0.isDefined) }
      + [(goAroundClimbGradient.field, goAroundClimbGradient.isDefined)]
  }

  fileprivate func with(otherLengths: [ReportFigure<UnitLength>]) -> Self {
    Self(
      Vref: Vref,
      approachSpeed: approachSpeed,
      landingRun: landingRun,
      landingDistance: landingDistance,
      landingFieldLength: landingFieldLength,
      meetsGoAroundClimbGradient: meetsGoAroundClimbGradient,
      goAroundClimbGradient: goAroundClimbGradient,
      goAroundClimbRate: goAroundClimbRate,
      speeds: speeds,
      limitWeights: limitWeights,
      otherLengths: otherLengths
    )
  }
}

extension ReportFigure {
  /// Whether the aircraft gives the field, itself or by derivation.
  fileprivate var isDefined: Bool { !figures.isEmpty }
}
