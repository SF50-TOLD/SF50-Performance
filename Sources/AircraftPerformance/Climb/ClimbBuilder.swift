import Foundation

/// Computes climb figures: settles each set of identities' choices once, then reads them level by
/// level.
struct ClimbBuilder {
  /// What a climb between two levels is given by.
  static let segmentIdentities: Set<Identity> = [
    .climbClimbTime, .climbClimbFuel, .climbClimbDistance
  ]

  private let calculator: PerformanceCalculator
  private let loadout: Loadout
  private let course: Measurement<UnitAngle>?
  private let identities: Set<Identity>
  private let context: ReportContext

  private var aircraft: Aircraft { calculator.aircraft }

  init(
    _ calculator: PerformanceCalculator,
    _ loadout: Loadout,
    course: Measurement<UnitAngle>?
  ) {
    self.calculator = calculator
    self.loadout = loadout
    self.course = course
    let aircraft = calculator.aircraft
    identities = aircraft.identities
    context = ReportContext(
      axes: aircraft.package.declaredVariations(in: aircraft.configuration.rawValue),
      variations: aircraft.package.variations(in: aircraft.configuration)
    )
  }

  /// What a level's figures are read from, for a schedule of a phase.
  static func profileIdentities(of phase: Phase) -> Set<Identity> {
    Set(["climb-rate", "climb-gradient", "speed-climb"].map { Identity(phase, $0) })
  }

  /// The weather of a level as inputs, with the wind along the course.
  private func environment(of level: ClimbLevel) -> EnvironmentInputs {
    var environment = EnvironmentInputs(elevation: level.altitude, conditions: level.conditions)
    environment.addAlongTrackWind(level.conditions, course: course)
    return environment
  }

  /// The values to compute identities with together, or nil where one has to be asked for or the
  /// given values don't resolve, which each figure then says for itself.
  private func settlement(of wanted: Set<Identity>, given: Choices) -> ResolvedChoices? {
    try? aircraft.choices(for: wanted.intersection(identities), given: given)
  }

  private func calculation(_ environment: EnvironmentInputs, choices: Choices) -> Calculation {
    var chosen = loadout
    chosen.choices = choices
    return Calculation(
      aircraft: aircraft,
      loadout: chosen,
      environment: environment,
      reader: calculator.reader,
      mode: calculator.mode,
      limits: .warn
    )
  }

  /// What raises notes about figures read from some inputs. An altitude of a climb is a pressure
  /// altitude, so nothing is said of taking it for one.
  private func notes(of calculation: Calculation, _ environment: EnvironmentInputs) -> ReportNotes {
    ReportNotes(
      aircraft: aircraft,
      policies: calculator.policies,
      loadout: loadout,
      inputs: calculation.inputs,
      origins: environment.origins.filter { $0.value != .fieldElevation },
      runway: nil
    )
  }

  private func questionNotes(
    _ questions: [ChoiceQuestion],
    _ settled: [ResolvedChoices],
    of raising: ReportNotes
  ) -> [PerformanceNote] {
    raising.notes(asking: questions, choices: nil)
      + settled.flatMap { raising.notes(asking: [], choices: $0) }
  }
}

// MARK: - Profile

extension ClimbBuilder {
  func profile(_ request: ClimbRequest) -> ClimbProfile {
    let schedules = request.schedules.map(settled)
    let read = ClimbLevel.filled(request.levels).map { read($0, schedules) }
    let data = read.flatMap(\.level.data.values)
    let questions = ChoiceQuestion.merged(data.flatMap(questions(of:)), in: context)
    var notes = PerformanceNote.withoutRepeats(read.map(\.notes))
    if let raising = read.first?.raising {
      notes += questionNotes(questions, schedules.compactMap(\.settlement), of: raising)
      notes += unused(by: data, raising)
    }
    return ClimbProfile(
      levels: read.map(\.level),
      questions: questions,
      notes: PerformanceNote.merged(notes)
    )
  }

  private func settled(_ schedule: ClimbSchedule) -> SettledSchedule {
    let given = loadout.choices.merging(schedule.choices)
    let settlement = settlement(of: Self.profileIdentities(of: schedule.phase), given: given)
    return SettledSchedule(
      schedule: schedule,
      choices: settlement?.choices ?? given,
      settlement: settlement
    )
  }

  private func read(_ level: ClimbLevel, _ schedules: [SettledSchedule]) -> ReadLevel {
    let environment = environment(of: level)
    let data = schedules.map { settled in
      (settled.schedule, climbData(settled, calculation(environment, choices: settled.choices)))
    }
    let raising = notes(of: calculation(environment, choices: loadout.choices), environment)
    let figures = data.flatMap { reported($0.1) }
    return ReadLevel(
      level: ClimbProfile.Level(
        altitude: level.altitude,
        conditions: level.conditions,
        data: Dictionary(data) { first, _ in first }
      ),
      notes: figures.flatMap(raising.statements(of:)),
      raising: raising
    )
  }

  private func climbData(_ settled: SettledSchedule, _ calculation: Calculation)
    -> ClimbProfile.ClimbData
  {
    let reader = FieldReader(calculation: calculation, identities: identities, context: context)
    let phase = settled.schedule.phase
    let rate: ReportFigure<UnitSpeed> = reader.field(.climbRate, Identity(phase, "climb-rate"))
    let speed: ReportFigure<UnitSpeed> = reader.field(.climbSpeed, Identity(phase, "speed-climb"))
    return ClimbProfile.ClimbData(
      gradient: reader.gradient(
        .climbGradient,
        Identity(phase, "climb-gradient"),
        from: rate,
        derives: calculator.policies.derivesGradientFromRate
      ),
      rate: rate,
      speed: speed,
      trueAirspeed: reader.trueAirspeed(of: speed)
    )
  }

  private func reported(_ data: ClimbProfile.ClimbData) -> [any ReportedFigure] {
    [data.gradient, data.rate, data.speed]
  }

  private func questions(of data: ClimbProfile.ClimbData) -> [ChoiceQuestion] {
    [data.gradient.question, data.rate.question, data.speed.question].compactMap(\.self)
  }

  /// The caller's choices and inputs that no figure of a field reads at any level.
  private func unused(by data: [ClimbProfile.ClimbData], _ raising: ReportNotes)
    -> [PerformanceNote]
  {
    Dictionary(grouping: data.flatMap(reported), by: \.field)
      .sorted { $0.key.rawValue < $1.key.rawValue }
      .flatMap { field, figures in raising.unused(by: figures.flatMap(\.figures), of: field) }
  }
}

// MARK: - Time, fuel and distance

extension ClimbBuilder {
  func segment(_ request: ClimbSegmentRequest) -> ClimbTimeFuelDistance {
    let top = environment(of: request.top)
    let bottom = environment(of: request.bottom)
    let settlement = settlement(
      of: Self.segmentIdentities,
      given: loadout.choices
    )
    let segment = Segment(
      calculation: calculation(top, choices: settlement?.choices ?? loadout.choices),
      start: bottom.inputs.merging(loadout.inputs),
      isUpward: request.top.altitude > request.bottom.altitude
    )
    let fuelIsMass = isMass(.climbClimbFuel, segment)
    let time: ReportFigure<UnitDuration> = figure(.timeToClimb, .climbClimbTime, segment)
    let fuelVolume: ReportFigure<UnitVolume> = figure(
      .fuelToClimb,
      .climbClimbFuel,
      segment,
      isGiven: !fuelIsMass
    )
    let fuelMass: ReportFigure<UnitMass> = figure(
      .fuelToClimb,
      .climbClimbFuel,
      segment,
      isGiven: fuelIsMass
    )
    let distance: ReportFigure<UnitLength> = figure(.distanceToClimb, .climbClimbDistance, segment)
    let reported: [any ReportedFigure] = [
      time, fuelIsMass ? fuelMass as any ReportedFigure : fuelVolume, distance
    ]
    let questions = ChoiceQuestion.merged(
      [time.question, fuelVolume.question, fuelMass.question, distance.question]
        .compactMap(\.self),
      in: context
    )
    let atTop = notes(of: segment.calculation, top)
    var atStart = segment.calculation
    atStart.inputs = atStart.inputs.merging(segment.start)
    let atBottom = notes(of: atStart, bottom)
    let notes =
      reported.flatMap { atTop.statements(of: $0) + atBottom.statements(of: $0) }
      + reported.flatMap { atTop.unused(by: $0.figures, of: $0.field) }
      + questionNotes(questions, settlement.map { [$0] } ?? [], of: atTop)
    return ClimbTimeFuelDistance(
      time: time,
      fuelVolume: fuelVolume,
      fuelMass: fuelMass,
      distance: distance,
      questions: questions,
      notes: PerformanceNote.merged(notes)
    )
  }

  /// Whether a figure between the ends is a mass: by its own unit, or where it has no value, by the
  /// one unit the package gives it in.
  private func isMass(_ identity: Identity, _ segment: Segment) -> Bool {
    let figure = segment.calculation.segment(identity, from: segment.start)
    let declared = aircraft.package.identityUnit(identity.rawValue).map(PackageUnit.init(rawValue:))
    return (figure.unit ?? declared)?.dimension is UnitMass
  }

  /// A cumulative figure between the ends, without a figure where the aircraft doesn't define it or
  /// the field isn't the one of its unit, and without a value where nothing is climbed.
  private func figure<UnitType: Dimension>(
    _ field: ReportField,
    _ identity: Identity,
    _ segment: Segment,
    isGiven: Bool = true
  ) -> ReportFigure<UnitType> {
    guard isGiven, identities.contains(identity) else {
      return ReportFigure(field: field, identity: identity, figure: nil, context: context)
    }
    var figure = ReportFigure<UnitType>(
      field: field,
      identity: identity,
      figure: segment.calculation.segment(identity, from: segment.start),
      of: segment.calculation,
      from: segment.start,
      context: context
    )
    if let value = figure.number.nominal, let reason = segment.noClimb(giving: value) {
      figure.withhold(for: reason)
    }
    if figure.figure?.refusal?.isWantOfWindData == true {
      figure.windRefusal = segment.refusedWind(identity)
    }
    return figure
  }
}

// MARK: - What is read

/// A schedule with the values its figures are computed with.
private struct SettledSchedule {
  let schedule: ClimbSchedule
  let choices: Choices
  let settlement: ResolvedChoices?
}

/// One level's figures, and what is said of them.
private struct ReadLevel {
  let level: ClimbProfile.Level
  let notes: [PerformanceNote]
  let raising: ReportNotes
}

/// The two ends of a climb.
private struct Segment {
  var calculation: Calculation

  /// The inputs at the start that differ from the calculation's, which are those at the end.
  var start: Inputs

  /// Whether the end is above the start.
  let isUpward: Bool

  /// Why a value from the start to the end isn't one of a climb, or nil where it is.
  func noClimb(giving value: Double) -> PerformanceNote.NoClimb? {
    guard isUpward else { return .topNotAboveBottom }
    return value < 0 ? .lessAtTop : nil
  }

  /// The wind a figure is refused for: the one at the end whose calm alone gives a figure, or at
  /// the top where only calm at both does. Nil where calm air gives none either.
  func refusedWind(_ identity: Identity) -> PerformanceNote.WindDirectionAlong? {
    let (atTop, atBottom) = (calculation.inputs.windAlongTrack, start.windAlongTrack)
    return [
      (atTop, calmed(top: true)), (atBottom, calmed(bottom: true)),
      (atTop, calmed(top: true, bottom: true))
    ]
    .first { wind, calm in
      wind != nil && calm.calculation.segment(identity, from: calm.start).refusal == nil
    }?.0
  }

  private func calmed(top: Bool = false, bottom: Bool = false) -> Self {
    var calm = self
    if top { calm.calculation.inputs = calculation.inputs.withoutWindAlongTrack() }
    if bottom { calm.start = start.withoutWindAlongTrack() }
    return calm
  }
}

extension Refusal {
  /// Whether it may be for the wind: the package has no data in it, or refuses it outright.
  fileprivate var isWantOfWindData: Bool { kind == .noData || kind == .unsupportedSelection }
}

extension Inputs {
  private static let alongTrack: [PerformanceNote.WindDirectionAlong: [Variable]] = [
    .headwind: [.headwind, .headwindAtAltitude], .tailwind: [.tailwind, .tailwindAtAltitude]
  ]

  /// Which way the wind blows along the course, or nil where none does.
  fileprivate var windAlongTrack: PerformanceNote.WindDirectionAlong? {
    Self.alongTrack.first { _, variables in
      variables.contains { (number(of: $0, in: UnitSpeed.knots) ?? 0) > 0 }
    }?.key
  }

  fileprivate func withoutWindAlongTrack() -> Self {
    var calm = self
    for variable in Self.alongTrack.values.joined() where calm[variable] != nil {
      calm.set(variable, Measurement(value: 0, unit: UnitSpeed.knots))
    }
    return calm
  }
}

// MARK: - Repeats

extension PerformanceNote {
  /// What the note says but for its numbers; nil for one that states none.
  private var repeatable: String? {
    kind.subject.map { "\(code) \($0) \(fields.map(\.rawValue).sorted())" }
  }

  /// The notes of each level in turn, but for those that differ only in their numbers from ones of a
  /// level before.
  static func withoutRepeats(_ levels: [[Self]]) -> [Self] {
    var said = Set<String>()
    return levels.flatMap { notes in
      let new = notes.filter { note in note.repeatable.map { !said.contains($0) } ?? true }
      said.formUnion(new.compactMap(\.repeatable))
      return new
    }
  }
}

extension PerformanceNote.Kind {
  /// What a note that states numbers is about; nil for one that states none.
  fileprivate var subject: String? {
    switch self {
      case .limitExceeded(let exceedance): "\(exceedance.name) \(exceedance.variable)"
      case .limitNotChecked(let name, _): name
      case .inputHeld(let variable, _, _, _): variable.rawValue
      case .offscale(_, let inputs, let isExtrapolated) where !inputs.isEmpty:
        "\(inputs.map(\.variable.rawValue)) \(isExtrapolated)"
      case .noFigure(let kind, _): "\(kind)".prefix { $0 != "(" }.description
      default: nil
    }
  }
}
