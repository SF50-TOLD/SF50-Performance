/// The values a calculation uses on a configuration's axes, and what gave each.
public struct ResolvedChoices: Sendable, Hashable {
  /// The full selection, implications and baselines included, for display.
  public let selection: Choices

  /// What to pass to the evaluator: everything but implications and baselines, which it adds itself.
  public let choices: Choices

  /// What gave each axis of the ``selection`` its value.
  public let origins: [Axis: ChoiceOrigin]
}

/// What gave an axis its value.
public enum ChoiceOrigin: Sendable, Hashable {
  /// The caller chose it.
  case caller

  /// The airframe's equipment fixes it.
  case equipment

  /// Another axis's value implies it.
  case implied

  /// The airframe's embodied modifications fit it alone.
  case embodied

  /// It is the axis's baseline.
  case baseline

  /// It is the one value with data for the principal figures of the identities' phases, or for
  /// equipment the one the airframe may have.
  case onlyValueWithData
}

extension Aircraft {
  /// The values to compute identities with: what the airframe fixes and the caller gives, and a
  /// default for each other axis that has one. A default is never a value a limit on a selection
  /// excludes.
  ///
  /// - Throws: A ``Refusal`` of kind ``Refusal/Kind/choiceRequired(axis:values:)`` for an axis the
  ///   identities depend on that has no default, and as the evaluator refuses a selection:
  ///   ``Refusal/Kind/unknownSelection`` or ``Refusal/Kind/contradictorySelection``, the latter also
  ///   for a given value that differs from the airframe's equipment. A configuration the airframe may
  ///   not fly, or a given value it can't have, is refused as ``Refusal/Kind/ineffectiveSelection``
  ///   before anything is asked, and so is a baseline it can't have that no answer would change.
  public func choices(for identities: Set<Identity>, given: Choices = [:]) throws(Refusal)
    -> ResolvedChoices
  {
    try choices(for: identities, given: given, dataflow: dataflow())
  }

  /// The values to compute identities with, as ``choices(for:given:)-(Set<Identity>,_)`` gives them,
  /// but without asking for an axis that nothing depends on at the inputs of `calculations`. Such an
  /// axis is left as it is. Only what `reader` can compute counts as data, where one is named.
  func choices(
    for identities: Set<Identity>,
    given: Choices,
    reader: TableReader?,
    at calculations: () -> [Evaluation]
  ) throws(Refusal) -> ResolvedChoices {
    try choices(for: identities, given: given, dataflow: dataflow(for: reader), at: calculations)
  }

  /// The values to compute a phase's principal identities with, as
  /// ``choices(for:given:)-(Set<Identity>,_)`` gives them.
  public func choices(for phase: Phase, given: Choices = [:]) throws(Refusal) -> ResolvedChoices {
    let dataflow = dataflow()
    return try choices(
      for: dataflow.principalIdentities(of: phase),
      given: given,
      dataflow: dataflow
    )
  }

  private func choices(
    for identities: Set<Identity>,
    given: Choices,
    dataflow: Dataflow,
    at calculations: () -> [Evaluation] = { [] }
  ) throws(Refusal) -> ResolvedChoices {
    try refuseContradicting(given)
    try refuseIneffective(given)
    let rule = DefaultRule(dataflow: dataflow, equipment: equipment, requested: identities)
    let settlement = try rule.settle(given)
    if !settlement.questions.isEmpty {
      let calculations = calculations()
      let question = settlement.questions.first {
        calculations.isEmpty
          || rule.isOpen($0, settlement, at: .init(calculations: calculations))
      }
      if let question { throw refusal(asking: question, settlement) }
    }
    try refuseAirframe(having: settlement.selection.values)
    return ResolvedChoices(settlement, equipment: equipment, given: given)
  }

  /// The values to compute identities with, or nil where the caller has to be asked for one or the
  /// given values don't resolve. Values the airframe can't have are refused as
  /// ``choices(for:given:)-(Set<Identity>,_)`` refuses them.
  func settledChoices(for identities: Set<Identity>, given: Choices, dataflow: Dataflow)
    throws(Refusal) -> ResolvedChoices?
  {
    do {
      return try choices(for: identities, given: given, dataflow: dataflow)
    } catch {
      if error.kind == .ineffectiveSelection { throw error }
      try refuseUnflyable()
      return nil
    }
  }

  private func refuseContradicting(_ given: Choices) throws(Refusal) {
    for (axis, values) in given.valuesByAxis.sorted(by: { $0.key < $1.key }) {
      if let fixed = equipment.valuesByAxis[axis], fixed != values {
        throw Refusal(
          .contradictorySelection,
          "\(axis.rawValue) is fixed by the airframe at \(fixed.values.sorted().map(\.rawValue))"
        )
      }
    }
  }

  /// Refuses given values that don't resolve, or that the airframe can't have, and a configuration it
  /// may not fly. A baseline it can't have is left for the values still to be settled to replace.
  private func refuseIneffective(_ given: Choices) throws(Refusal) {
    let selection = try package.resolve(
      equipment.merging(given).evaluatorChoices,
      configuration: configuration.rawValue,
      airframe: airframe
    )
    try refuseAirframe(
      having: selection.values.filter { selection.origins[$0.key] != .baseline }
    )
  }

  /// Refuses values the airframe can't have, and a configuration it may not fly.
  private func refuseAirframe(having selection: ResolvedSelection) throws(Refusal) {
    try package.refuseAirframe(
      airframe,
      configuration: configuration.rawValue,
      selection: selection
    )
  }

  /// A question's refusal or, where each answer leaves a value on another axis that the airframe can't
  /// have and that isn't asked about, the refusal of that value.
  private func refusal(asking question: DefaultRule.Question, _ settlement: DefaultRule.Settlement)
    -> Refusal
  {
    let asked = Set(settlement.questions.map(\.axis.rawValue))
    var lasting: Refusal?
    for candidate in question.candidates {
      let answer = [question.axis.rawValue: VariationChoice.one(candidate.value)]
      do throws(Refusal) {
        let selection = try package.resolve(
          settlement.explicit.merging(answer) { $1 },
          configuration: configuration.rawValue,
          airframe: airframe
        )
        try refuseAirframe(having: selection.values.filter { !asked.contains($0.key) })
        return question.refusal
      } catch {
        lasting = lasting ?? error
      }
    }
    return lasting ?? question.refusal
  }

  /// Refuses a configuration the airframe may not fly.
  private func refuseUnflyable() throws(Refusal) {
    if let refusal = package.refusal(of: configuration.rawValue, on: airframe) { throw refusal }
  }
}

extension ResolvedChoices {
  init(_ settlement: DefaultRule.Settlement, equipment: Choices, given: Choices) {
    let selection = settlement.selection
    var origins = [Axis: ChoiceOrigin]()
    var passed = ResolvedSelection()
    for (name, values) in selection.values {
      let axis = Axis(rawValue: name)
      let origin: ChoiceOrigin =
        switch selection.origins[name] ?? .chosen {
          case .chosen where equipment.valuesByAxis[axis] != nil: .equipment
          case .chosen where given.valuesByAxis[axis] != nil: .caller
          case .chosen: .onlyValueWithData
          case .implied: .implied
          case .embodied: .embodied
          case .baseline: .baseline
        }
      origins[axis] = origin
      if origin != .implied && origin != .baseline { passed[name] = values }
    }
    self.init(selection: Choices(selection.values), choices: Choices(passed), origins: origins)
  }
}

/// Settles a value on each axis the requested identities depend on, taking a default where there is
/// one and asking where there isn't.
///
/// An equipment axis nothing fixes is asked unless the airframe may have only one of its values. An
/// operational axis takes the one value with data for the principal identities, and is asked where
/// a requested identity has data under another value and none under that one. A baseline a limit on
/// a selection excludes counts as no default.
struct DefaultRule {
  private let dataflow: Dataflow
  private let equipment: Choices
  private let requested: [String]

  /// The identities whose data settles a default: those of each requested identity's phase, or the
  /// identity itself where it has no phase.
  private let principal: [String]

  private var scope: Set<String> { Set(principal).union(requested) }

  init(dataflow: Dataflow, equipment: Choices, requested: Set<Identity>) {
    self.dataflow = dataflow
    self.equipment = equipment
    self.requested = requested.map(\.rawValue).sorted()
    let principal = requested.flatMap { identity in
      identity.phase.map { Array(dataflow.principalIdentities(of: $0)) } ?? [identity]
    }
    self.principal = Set(principal.map(\.rawValue)).sorted()
  }

  func settle(_ given: Choices) throws(Refusal) -> Settlement {
    var explicit = equipment.merging(given).evaluatorChoices
    while true {
      let selection = try dataflow.package.resolve(
        explicit,
        configuration: dataflow.configuration,
        airframe: dataflow.airframe
      )
      let open = openAxes(explicit, selection)
      guard let taken = open.lazy.compactMap({ axis in axis.value.map { (axis.name, $0) } }).first
      else {
        return Settlement(
          explicit: explicit,
          selection: selection,
          questions: open.compactMap(\.question)
        )
      }
      explicit[taken.0] = .one(taken.1)
    }
  }

  /// Whether a requested identity depends on what a question asks at the inputs given.
  func isOpen(_ question: Question, _ settlement: Settlement, at inputs: Dataflow.GivenInputs)
    -> Bool
  {
    let axis = question.axis.rawValue
    let bounding = exceededLimits(settlement.selection.values).filter {
      $0.bounds == axis && settlement.selection.origins[axis] == .baseline
        && dataflow.mayPass($0.where, settlement.selection.values, at: inputs)
    }
    return requested.contains { identity in
      dataflow.neededAxes(of: identity, settlement.explicit, at: inputs)[axis] != nil
        || bounding.contains { $0.identities.contains(identity) }
    }
  }

  /// The question of an axis the evaluator found a requested identity to depend on: which to take of
  /// the values with data, or where none has any, of those the airframe may have.
  func question(on name: String, _ choices: Choices, reason: String) -> Question? {
    guard let axis = dataflow.axes[name] else { return nil }
    let explicit = choices.evaluatorChoices
    let withData = dataValues(axis, Set(requested), explicit)
    let values = withData.isEmpty ? dataflow.possibleValues(of: name) : withData
    return Question(axis, candidates(values, on: name, explicit), reasons: [reason])
  }

  /// The axes still to be settled, equipment first, then by name.
  private func openAxes(_ explicit: [String: VariationChoice], _ selection: Selection)
    -> [OpenAxis]
  {
    let needs = Dictionary(
      uniqueKeysWithValues: scope.map { ($0, dataflow.neededAxes(of: $0, explicit)) }
    )
    let excluded = excludedBaselines(selection)
    let names = Set(needs.values.flatMap(\.keys)).union(excluded.keys)
    return names.compactMap { dataflow.axes[$0] }
      .sorted { ($0.isEquipment ? 0 : 1, $0.name) < ($1.isEquipment ? 0 : 1, $1.name) }
      .map { axis in
        let needing = scope.filter { needs[$0]?[axis.name] != nil }
          .union(excluded[axis.name] ?? [])
        let reasons = requested.flatMap { needs[$0]?[axis.name] ?? [] }
        return open(axis, needing: needing, reasons: reasons, explicit: explicit)
      }
  }

  /// An axis with its default, or else its question: which value to take of those with data, or for
  /// equipment of those the airframe may have.
  ///
  /// An operational axis has no default where a requested identity has data under some value, but
  /// none under the one the principal identities have data for.
  private func open(
    _ axis: Variation,
    needing: Set<String>,
    reasons: [String],
    explicit: [String: VariationChoice]
  ) -> OpenAxis {
    let values =
      axis.isEquipment
      ? dataflow.possibleValues(of: axis.name)
      : valuesDespiteCondition(axis, needing, explicit) ?? dataValues(axis, needing, explicit)
    var candidates = candidates(values, on: axis.name, explicit)
    let allowed = candidates.filter(\.prohibitions.isEmpty)
    var value =
      allowed.count == 1 && (!axis.isEquipment || values.count == 1) ? allowed[0].value : nil
    if let taken = value, !axis.isEquipment,
      misses(taken, on: axis.name, needing.intersection(requested), explicit)
    {
      let instead = valuesWithData(needing.intersection(requested), on: axis.name, explicit)
      candidates = self.candidates(instead, on: axis.name, explicit)
      value = nil
    }
    let isAsked = value == nil && !candidates.isEmpty && !needing.isDisjoint(with: requested)
    return OpenAxis(
      name: axis.name,
      value: value,
      question: isAsked ? Question(axis, candidates, reasons: Set(reasons).sorted()) : nil
    )
  }

  /// Whether one of the identities has data under a value of an axis, but none under `value`.
  private func misses(
    _ value: String,
    on axis: String,
    _ identities: Set<String>,
    _ explicit: [String: VariationChoice]
  ) -> Bool {
    identities.contains { identity in
      let found = valuesWithData([identity], on: axis, explicit)
      return !found.isEmpty && !found.contains(value)
    }
  }

  /// The values the airframe may have under which a principal identity that needs the axis has data,
  /// or, when none does, one of the others does.
  private func dataValues(
    _ axis: Variation,
    _ needing: Set<String>,
    _ explicit: [String: VariationChoice]
  ) -> [String] {
    let found = valuesWithData(needing.intersection(principal), on: axis.name, explicit)
    return found.isEmpty ? valuesWithData(needing, on: axis.name, explicit) : found
  }

  /// The values the principal identities have data under with nothing chosen about the runway, where
  /// what was chosen leaves them none. A figure that isn't theirs then settles on the value it would
  /// on any other runway. Nil where they have data as it is, or none either way.
  private func valuesDespiteCondition(
    _ axis: Variation,
    _ needing: Set<String>,
    _ explicit: [String: VariationChoice]
  ) -> [String]? {
    let runway = Set(RunwayVocabulary.axes.map(\.rawValue))
    let without = explicit.filter { !runway.contains($0.key) }
    guard !runway.contains(axis.name), without.count < explicit.count,
      valuesWithData(needing.intersection(principal), on: axis.name, explicit).isEmpty
    else { return nil }
    let depending = principal.filter { dataflow.neededAxes(of: $0, without)[axis.name] != nil }
    let values = valuesWithData(Set(depending), on: axis.name, without)
    return values.isEmpty ? nil : values
  }

  /// The values the airframe may have under which one of the identities has data.
  private func valuesWithData(
    _ identities: Set<String>,
    on axis: String,
    _ explicit: [String: VariationChoice]
  ) -> [String] {
    dataflow.possibleValues(of: axis).filter { value in
      let assumed = explicit.merging([axis: .one(value)]) { $1 }
      return identities.contains { dataflow.hasData($0, assumed) }
    }
  }

  /// The limits on a selection that the identities being settled would be beyond.
  private func exceededLimits(_ selection: ResolvedSelection) -> [PackageLimit] {
    (dataflow.package.limits[dataflow.configuration] ?? []).filter { limit in
      guard case .values(let allowed) = limit.value, let axis = limit.bounds,
        let chosen = selection[axis]
      else { return false }
      return !chosen.isSubset(of: allowed) && !scope.isDisjoint(with: limit.identities)
        && dataflow.package.mightApply(
          limit,
          in: dataflow.configuration,
          selection: selection,
          airframe: dataflow.airframe
        )
    }
  }

  /// The values that can be chosen on an axis beside the others, each with the limits on a selection
  /// that choosing it puts the calculation beyond, those it was already beyond on other axes aside.
  private func candidates(
    _ values: [String],
    on axis: String,
    _ explicit: [String: VariationChoice]
  ) -> [Candidate] {
    var without = explicit
    without[axis] = nil
    let already = Set(
      dataflow.selection(of: without).map { exceededLimits($0).map(\.name) } ?? []
    )
    return values.compactMap { value in
      dataflow.selection(of: without.merging([axis: .one(value)]) { $1 }).map { chosen in
        let prohibiting = exceededLimits(chosen).filter {
          !already.contains($0.name) || $0.bounds == axis
        }
        return Candidate(value: value, prohibitions: Set(prohibiting.map(\.name)).sorted())
      }
    }
  }

  /// Each axis whose baseline a limit excludes, with the identities that limit bounds.
  private func excludedBaselines(_ selection: Selection) -> [String: Set<String>] {
    exceededLimits(selection.values).reduce(into: [:]) { found, limit in
      guard let axis = limit.bounds, selection.origins[axis] == .baseline else { return }
      found[axis, default: []].formUnion(scope.intersection(limit.identities))
    }
  }

  /// What the rule settled, and what it has to ask.
  struct Settlement {
    /// The values given and taken, which the selection is resolved from.
    let explicit: [String: VariationChoice]

    let selection: Selection
    let questions: [Question]
  }

  /// A value of an axis, and the limits that prohibit it.
  struct Candidate {
    let value: String
    let prohibitions: [String]

    var warning: String? {
      prohibitions.isEmpty
        ? nil : "\(value) is prohibited by \(prohibitions.joined(separator: ", "))"
    }
  }

  /// An axis the caller has to choose.
  struct Question {
    let axis: Axis
    let reasons: [String]

    /// The values to choose from: those no limit prohibits where there are any, but every one of
    /// equipment, which the airframe has whether or not a limit allows it.
    let candidates: [Candidate]

    var refusal: Refusal {
      let notes = candidates.compactMap(\.warning) + reasons
      let why = notes.isEmpty ? "" : ": \(notes.joined(separator: "; "))"
      return Refusal(
        .choiceRequired(axis: axis, values: candidates.map { AxisValue(rawValue: $0.value) }),
        "\(axis.rawValue) needs a choice from \(candidates.map(\.value))\(why)"
      )
    }

    init(_ axis: Variation, _ candidates: [Candidate], reasons: [String]) {
      let allowed = candidates.filter(\.prohibitions.isEmpty)
      self.axis = Axis(rawValue: axis.name)
      self.candidates = axis.isEquipment || allowed.isEmpty ? candidates : allowed
      self.reasons = reasons
    }
  }

  private struct OpenAxis {
    let name: String

    /// The default it takes.
    let value: String?

    let question: Question?
  }
}
