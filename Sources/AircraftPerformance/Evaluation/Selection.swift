/// Resolves chosen variation values into a complete selection, as Data-Extraction's
/// `docs/data-package.md` specifies under "Variations".
struct Selection: Sendable, Equatable {
  /// The values of every axis that has one.
  private(set) var values = ResolvedSelection()

  /// What gave each axis its value.
  private(set) var origins = [String: Origin]()

  private init() {}

  /// The chosen values, those the airframe's embodied modifications choose, the values they imply,
  /// and each other axis's baseline.
  ///
  /// An axis that another unset axis's baseline implies a value for takes that value rather than its
  /// own baseline, whatever order the axes are declared in.
  ///
  /// - Parameters:
  ///   - variations: A configuration's axes.
  ///   - choices: The chosen values.
  ///   - airframe: What is stated of the airframe.
  ///   - ineffective: Each axis and value no airframe of the configuration has, which modifications
  ///     never choose.
  static func resolve(
    _ variations: [String: Variation],
    choices: [String: VariationChoice],
    airframe: Airframe = Airframe(),
    ineffective: Set<AxisPair> = []
  ) throws(Refusal) -> Self {
    var selection = Self()
    try selection.choose(variations, sorted(choices), as: .chosen)
    if airframe.embodied != nil {
      let chosen = selection.embodiedValues(variations, airframe, ineffective)
      try selection.choose(variations, chosen, as: .embodied)
    }
    try selection.takeBaselines(variations)
    return selection
  }

  private static func sorted<Value>(_ values: [String: Value]) -> [(axis: String, value: Value)] {
    values.sorted { $0.key < $1.key }.map { (axis: $0.key, value: $0.value) }
  }

  /// Everything one value implies on other axes, directly or through what it implies.
  static func implications(
    _ variations: [String: Variation],
    of chosen: AxisPair
  ) throws(Refusal) -> VariationValues {
    var found = VariationValues()
    guard let variation = variations[chosen.axis] else { return found }
    var pending = Array(try variation.value(chosen.value).implies)
    while let (other, value) = pending.popLast() {
      guard let otherVariation = variations[other], found[other] == nil, other != chosen.axis else {
        continue
      }
      found[other] = value
      pending.append(contentsOf: try otherVariation.value(value).implies)
    }
    return found
  }

  /// Each unset axis that follows modifications and the one value it can take on the airframe,
  /// leaving out an axis with none or several.
  private func embodiedValues(
    _ variations: [String: Variation],
    _ airframe: Airframe,
    _ ineffective: Set<AxisPair>
  ) -> [(axis: String, value: VariationChoice)] {
    variations.values.filter { values[$0.name] == nil && $0.followsModifications }
      .sorted { $0.name < $1.name }
      .compactMap { variation in
        let fitting = variation.values.filter { value in
          !ineffective.contains(AxisPair(axis: variation.name, value: value.name))
            && value.effectivity.contains { $0.admits(airframe) }
        }
        guard fitting.count == 1 else { return nil }
        return (axis: variation.name, value: .one(fitting[0].name))
      }
  }

  private mutating func takeBaselines(_ variations: [String: Variation]) throws(Refusal) {
    while true {
      let pending = variations.keys.sorted().compactMap { axis -> AxisPair? in
        guard values[axis] == nil, let baseline = variations[axis]?.baseline else { return nil }
        return AxisPair(axis: axis, value: baseline)
      }
      guard let first = pending.first else { return }
      var implied = Set<String>()
      for baseline in pending {
        implied.formUnion(try Self.implications(variations, of: baseline).keys)
      }
      let next = pending.first { !implied.contains($0.axis) } ?? first
      try choose(variations, [(axis: next.axis, value: .one(next.value))], as: .baseline)
    }
  }

  /// Adds `choices`, which `origin` gave, and everything they imply.
  private mutating func choose(
    _ variations: [String: Variation],
    _ choices: [(axis: String, value: VariationChoice)],
    as origin: Origin
  ) throws(Refusal) {
    var pending = choices.map { ($0.axis, $0.value, origin) }[...]
    while let (axis, choice, origin) = pending.popFirst() {
      guard let variation = variations[axis] else {
        throw Refusal(
          .unknownSelection,
          "No variation \(axis.debugDescription); choose from \(variations.keys.sorted())"
        )
      }
      let chosen = try variation.chosen(choice)
      let held = Set(chosen.map(\.name))
      if let existing = values[axis] {
        guard existing == held else {
          throw Refusal(
            .contradictorySelection,
            "\(axis) is both \(existing.sorted()) and \(held.sorted())"
          )
        }
        continue
      }
      values[axis] = held
      origins[axis] = origin
      pending.append(
        contentsOf: chosen.flatMap { Self.sorted($0.implies) }
          .map { ($0.axis, .one($0.value), .implied) }
      )
    }
  }

  /// What gave an axis its value.
  enum Origin: Sendable, Equatable {
    case chosen, embodied, implied, baseline
  }
}
