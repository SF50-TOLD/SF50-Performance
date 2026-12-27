import Foundation

/// Raises a report's notes: what each figure says by itself, and what it says against what the
/// caller and the environment gave.
struct ReportNotes {
  let aircraft: Aircraft
  let policies: PerformancePolicies

  /// What the caller gave.
  let loadout: Loadout

  /// The inputs the figures were computed with.
  let inputs: Inputs

  /// Where the inputs derived from the runway and the weather came from.
  let origins: [Variable: InputOrigin]

  /// The runway as the aircraft describes it, or nil where it can't.
  let runway: RunwayResolution?

  /// The notes of some fields' figures.
  func notes(of figures: [any ReportedFigure]) -> [PerformanceNote] {
    figures.flatMap { figure in
      statements(of: figure) + unused(by: figure.figures, of: figure.field)
        + runwayNotShown(by: figure)
    }
  }

  /// What a figure says by itself, the effects it leaves out, and the inputs assumed for it.
  func statements(of figure: any ReportedFigure) -> [PerformanceNote] {
    figure.notes(of: aircraft.package, policies: policies) + effectsLeftOut(of: figure)
      + assumptions(of: figure)
  }

  private func effectsLeftOut(of figure: any ReportedFigure) -> [PerformanceNote] {
    guard figure.number.nominal != nil else { return [] }
    return figure.figures.flatMap(aircraft.notesUnapplied(in:))
      .map { PerformanceNote(.configurationNote($0), [figure.field]) }
  }

  /// The questions to answer, and the notes the package has for the values chosen.
  func notes(asking questions: [ChoiceQuestion], choices: ResolvedChoices?) -> [PerformanceNote] {
    let asked = questions.map { question in
      PerformanceNote(
        .choiceRequired(axis: question.axis, label: question.label, values: question.values),
        question.fields
      )
    }
    let guidance = choices.map { aircraft.notes(matching: $0) } ?? []
    return asked + guidance.map { PerformanceNote(.configurationNote($0)) }
  }

  /// The inputs assumed that a field's figures read.
  private func assumptions(of figure: any ReportedFigure) -> [PerformanceNote] {
    let given = loadout.inputs.variables
    return origins.sorted { $0.key < $1.key }.compactMap { variable, origin in
      guard let assumption = assumption(of: origin), inputs[variable] != nil,
        !given.contains(variable), isRead(variable, by: figure)
      else { return nil }
      return PerformanceNote(.assumed(assumption), [figure.field])
    }
  }

  private func assumption(of origin: InputOrigin) -> PerformanceNote.Assumption? {
    switch origin {
      case .conditions, .runway, .caller: nil
      case .fieldElevation: .pressureAltitudeFromFieldElevation
      case .standardAtmosphere: .standardTemperature
      case .assumedLevel: .levelRunway
      case .assumedSteadyWind: .steadyWind
      case .undirectedWind: .undirectedWind
      case .assumedStillAir: .stillAir
    }
  }

  /// Whether the field's value rests on an input. A gradient derived from a rate reads the
  /// atmosphere for the true airspeed.
  private func isRead(_ variable: Variable, by figure: any ReportedFigure) -> Bool {
    let isOfAtmosphere = variable == .altitude || variable == .isaDeviation
    let isDerived = figure.policies.contains { $0.kind == .gradientFromRate }
    return isOfAtmosphere && isDerived
      || figure.figures.contains { $0.refusal == nil && !$0.unreadInputs.contains(variable) }
  }

  /// The caller's choices and inputs that aren't part of a field, runway descriptions aside, and
  /// the choices its figures leave open.
  func unused(by figures: [Figure], of field: ReportField) -> [PerformanceNote] {
    let computed = figures.filter { $0.refusal == nil }
    guard !computed.isEmpty else { return [] }
    let choices = loadout.choices.valuesByAxis
      .filter { !RunwayVocabulary.axes.contains($0.key) }
      .sorted { $0.key < $1.key }
      .filter { axis, values in
        computed.allSatisfy { $0.unreadChoices.valuesByAxis[axis] == values }
      }
      .map { PerformanceNote.Kind.choiceNotUsed($0.key, $0.value) }
    let inputs = loadout.additionalInputs.variables
      .subtracting(RunwayVocabulary.inputs)
      .sorted()
      .filter { variable in computed.allSatisfy { $0.unreadInputs.contains(variable) } }
      .map { PerformanceNote.Kind.inputNotUsed($0) }
    let open = Set(computed.flatMap(\.unsetAxes))
      .sorted()
      .map { PerformanceNote.Kind.choiceOpen($0) }
    return (choices + inputs + open).map { PerformanceNote($0, [field]) }
  }

  /// The caller's description of the runway that a length left unread, where nothing else says the
  /// condition isn't in it.
  private func runwayNotShown(by figure: any ReportedFigure) -> [PerformanceNote] {
    let computed = figure.figures.filter { $0.refusal == nil }
    guard figure.field.identity?.phase != .climb,
      figure.field.identity?.isLength(of: aircraft) ?? (figure.field == .otherLengths),
      !computed.isEmpty, figure.runwayCondition.isEmpty
    else { return [] }
    let axes = loadout.choices.valuesByAxis
      .filter { RunwayVocabulary.axes.contains($0.key) }
      .filter { axis, values in
        replaced(axis, values) || computed.contains { $0.unreadChoices.valuesByAxis[axis] != nil }
      }
      .map(\.key)
      .sorted()
    let inputs = loadout.additionalInputs.variables
      .intersection(RunwayVocabulary.inputs)
      .filter { variable in computed.contains { $0.unreadInputs.contains(variable) } }
      .sorted()
    guard !axes.isEmpty || !inputs.isEmpty else { return [] }
    return [PerformanceNote(.runwayConditionNotShown(axes: axes, inputs: inputs), [figure.field])]
  }

  /// Whether the runway's description gives an axis another value than the caller's.
  private func replaced(_ axis: Axis, _ values: ChosenValues) -> Bool {
    guard let picked = runway?.picks.valuesByAxis[axis] else { return false }
    return picked != values
  }
}

extension Identity {
  fileprivate func isLength(of aircraft: Aircraft) -> Bool {
    aircraft.package.identityUnit(rawValue)
      .map { PackageUnit(rawValue: $0).dimension is UnitLength } ?? false
  }
}
