/// One axis as it bears on the identities asked about.
public struct AxisOptions: Sendable, Hashable {
  /// The axis, as the configuration has it.
  public let variation: VariationInfo

  /// Its values, in the order of ``VariationInfo/values``.
  public let options: [AxisOption]

  /// What the calculation does on this axis when the caller chooses nothing.
  public let defaultChoice: DefaultChoice
}

/// One value of an axis, and what choosing it gives.
public struct AxisOption: Sendable, Hashable {
  /// The value.
  public let value: AxisValue

  /// Its name in words, which need not be the manual's.
  public let label: String

  /// Whether it gives a figure for any of the identities asked about, and if not, why.
  public let availability: Availability

  /// The requested identities this value gives nothing for, and why, where others have data.
  public let unavailable: [Identity: Availability]

  /// Limits that rule this value out. The value still computes, with a warning.
  public let prohibitions: [OperatingLimit]
}

/// Whether an axis value has data.
public enum Availability: Sendable, Hashable {
  /// The package has data under it, which inputs may still lie outside.
  case available

  /// The manual permits the value but prints no data for it.
  case unsupported(reason: String)

  /// The package holds no data for it, though the manual may print some.
  case unextracted(reason: String)

  /// No airframe of this configuration, or not this airframe, has the value.
  case ineffective(reason: String)

  /// No table gives a figure under it.
  case noData

  /// Which of two want of data explains a value best, the lower first.
  fileprivate var precedence: Int {
    switch self {
      case .available: 0
      case .ineffective: 1
      case .unsupported: 2
      case .unextracted: 3
      case .noData: 4
    }
  }
}

/// What a calculation does on an axis the caller chooses nothing on.
public enum DefaultChoice: Sendable, Hashable {
  /// The airframe's equipment fixes it.
  case equipment(ChosenValues)

  /// The airframe's embodied modifications fit one value.
  case embodied(AxisValue)

  /// Another axis's value implies one.
  case implied(AxisValue)

  /// It takes the axis's baseline.
  case baseline(AxisValue)

  /// It takes the one value with data for the principal figures of the identities' phases, or for
  /// equipment the one the airframe may have.
  case onlyValueWithData(AxisValue)

  /// The caller must choose: the results depend on the axis, and several values may apply.
  case required

  /// Nothing is chosen, and results stand without it. A correction that names the axis is left out.
  case unset
}

extension Aircraft {
  /// Every axis that bears on identities, sorted by axis, with what each of its values gives.
  ///
  /// - Parameters:
  ///   - identities: What is to be computed.
  ///   - given: Values already chosen on other axes.
  /// - Throws: A ``Refusal`` of kind ``Refusal/Kind/ineffectiveSelection`` for a configuration the
  ///   airframe may not fly, or a value it can't have, as ``choices(for:given:)-(Set<Identity>,_)``
  ///   refuses it.
  public func options(for identities: Set<Identity>, given: Choices = [:]) throws(Refusal)
    -> [AxisOptions]
  {
    try options(for: identities, given: given, dataflow: dataflow())
  }

  /// Every axis that bears on a phase's principal identities, as
  /// ``options(for:given:)-(Set<Identity>,_)`` gives them.
  public func options(for phase: Phase, given: Choices = [:]) throws(Refusal) -> [AxisOptions] {
    let dataflow = dataflow()
    return try options(
      for: dataflow.principalIdentities(of: phase),
      given: given,
      dataflow: dataflow
    )
  }

  private func options(for identities: Set<Identity>, given: Choices, dataflow: Dataflow)
    throws(Refusal) -> [AxisOptions]
  {
    _ = try settledChoices(for: identities, given: given, dataflow: dataflow)
    let explicit = equipment.merging(given)
    let met = identities.reduce(into: Set<String>()) {
      $0.formUnion(dataflow.axes(metBy: $1.rawValue, explicit.evaluatorChoices))
    }
    let builder = OptionBuilder(
      dataflow: dataflow,
      requested: identities.map(\.rawValue).filter(dataflow.identities.contains).sorted()
    )
    let rule = DefaultRule(dataflow: dataflow, equipment: equipment, requested: identities)
    return package.variations(in: configuration)
      .filter { met.contains($0.axis.rawValue) }
      .map { variation in
        AxisOptions(
          variation: variation,
          options: variation.values.map { builder.option($0, on: variation.axis, explicit) },
          defaultChoice: defaultChoice(on: variation.axis, rule: rule, given: given)
        )
      }
  }

  private func defaultChoice(on axis: Axis, rule: DefaultRule, given: Choices) -> DefaultChoice {
    if let fixed = equipment.valuesByAxis[axis] { return .equipment(fixed) }
    var others = given
    others[all: axis] = []
    guard let settlement = try? rule.settle(others) else { return .unset }
    if settlement.questions.contains(where: { $0.axis == axis }) { return .required }
    let name = axis.rawValue
    guard let value = settlement.selection.values.onlyValue(on: name).map(AxisValue.init(rawValue:))
    else { return .unset }
    return switch settlement.selection.origins[name] {
      case .embodied: .embodied(value)
      case .implied: .implied(value)
      case .baseline: .baseline(value)
      case .chosen, nil: .onlyValueWithData(value)
    }
  }
}

/// Judges each value of an axis for the identities asked about.
private struct OptionBuilder {
  let dataflow: Dataflow
  let requested: [String]

  func option(_ value: VariationValueInfo, on axis: Axis, _ explicit: Choices) -> AxisOption {
    var assumed = explicit
    assumed[axis] = value.value
    let choices = assumed.evaluatorChoices
    var others = explicit
    others[all: axis] = []
    let found = requested.map { identity in
      let availability =
        ineffectiveness(of: value, on: axis)
        ?? availability(of: identity, choices, others: others.evaluatorChoices, axis: axis)
      return (identity: Identity(rawValue: identity), availability: availability)
    }
    let best = found.map(\.availability).min { $0.precedence < $1.precedence } ?? .noData
    let unavailable = found.filter { $0.availability != .available }
    return AxisOption(
      value: value.value,
      label: value.label,
      availability: best,
      unavailable: best == .available
        ? Dictionary(uniqueKeysWithValues: unavailable.map { ($0.identity, $0.availability) })
        : [:],
      prohibitions: prohibitions(of: value.value, on: axis, choices)
    )
  }

  /// Why no airframe in question has a value, or nil when one may.
  private func ineffectiveness(of value: VariationValueInfo, on axis: Axis) -> Availability? {
    let name = value.value.rawValue
    if dataflow.ineffective.contains(AxisPair(axis: axis.rawValue, value: name)) {
      let refusal = dataflow.package.refusals[dataflow.configuration]?.first {
        $0.kind == .ineffective && $0.conditions == [axis.rawValue: name]
      }
      return .ineffective(reason: refusal?.reason ?? "")
    }
    guard let effectivity = try? dataflow.axes[axis.rawValue]?.value(name).effectivity,
      !effectivity.admit(dataflow.airframe)
    else { return nil }
    return .ineffective(reason: effectivity.wording)
  }

  private func availability(
    of identity: String,
    _ choices: [String: VariationChoice],
    others: [String: VariationChoice],
    axis: Axis
  ) -> Availability {
    guard dataflow.selection(of: choices) != nil else { return .noData }
    if dataflow.hasData(identity, choices) { return .available }
    let refused = dataflow.obstacles(to: identity, choices).compactMap { refusal in
      switch refusal.kind {
        case .ineffective: Availability.ineffective(reason: refusal.reason)
        case .unsupported: .unsupported(reason: refusal.reason)
        case .unextracted: .unextracted(reason: refusal.reason)
        case .unselected: nil
      }
    }
    if let worst = refused.min(by: { $0.precedence < $1.precedence }) { return worst }
    return dataflow.isConditioned(identity, on: axis.rawValue, others) ? .noData : .available
  }

  private func prohibitions(
    of value: AxisValue,
    on axis: Axis,
    _ choices: [String: VariationChoice]
  ) -> [OperatingLimit] {
    guard let selection = dataflow.selection(of: choices) else { return [] }
    return (dataflow.package.limits[dataflow.configuration] ?? []).filter { limit in
      guard case .values(let allowed) = limit.value, limit.bounds == axis.rawValue else {
        return false
      }
      return !allowed.contains(value.rawValue)
        && !Set(requested).isDisjoint(with: limit.identities)
        && dataflow.package.mightApply(
          limit,
          in: dataflow.configuration,
          selection: selection,
          airframe: dataflow.airframe
        )
    }
    .map { OperatingLimit($0, of: dataflow.package) }
  }
}
