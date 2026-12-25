/// One axis of alternatives: flaps, runway surface, equipment.
struct Variation: Sendable {
  let name: String

  let kind: AxisKind

  var baseline: String?
  let description: String

  /// Its values, in the order they are listed to a user.
  var values: [Value]

  /// Whether it holds several values at once.
  let allowsMultiple: Bool

  /// Whether it is fixed for an airframe rather than chosen per calculation.
  var isEquipment: Bool { kind == .equipment }

  /// Whether the airframe's embodied modifications can choose its value: an equipment axis whose
  /// every value's effectivity names a modification.
  var followsModifications: Bool {
    isEquipment && values.allSatisfy(\.namesModification)
  }

  var valueNames: [String] { values.map(\.name) }

  init(name: String, entry: Manifest.Variation) throws(Refusal) {
    self.name = name
    kind = try AxisKind(declared: entry.kind, as: "kind", by: name)
    baseline = entry.baseline
    description = entry.description
    values = try entry.order.map { value throws(Refusal) in
      guard let declared = entry.values[value] else {
        throw Refusal(.invalidPackage, "\(name) orders a value it doesn't declare: \(value)")
      }
      return Value(name: value, entry: declared)
    }
    allowsMultiple = entry.multiple ?? false
  }

  func value(_ name: String) throws(Refusal) -> Value {
    guard let value = values.first(where: { $0.name == name }) else {
      throw Refusal(
        .unknownSelection,
        "\(self.name) has no value \(name.debugDescription); choose from \(valueNames)"
      )
    }
    return value
  }

  /// The values a choice names on the axis. A list is only for an axis that holds several values,
  /// and names at least one, its baseline only alone.
  func chosen(_ choice: VariationChoice) throws(Refusal) -> [Value] {
    switch choice {
      case .one(let name): return [try value(name)]
      case .several(let names):
        guard allowsMultiple else {
          throw Refusal(.contradictorySelection, "\(name) holds one value, not \(names)")
        }
        var seen = Set<String>()
        let chosen = try names.filter { seen.insert($0).inserted }
          .map { name throws(Refusal) in try value(name) }
        guard !chosen.isEmpty else {
          throw Refusal(
            .unknownSelection,
            "\(name) is chosen without a value; leave it out to leave it unset"
          )
        }
        if chosen.count > 1, let baseline, seen.contains(baseline) {
          throw Refusal(
            .contradictorySelection,
            "\(name) is \(baseline.debugDescription) alone, not \(names)"
          )
        }
        return chosen
    }
  }

  /// The axis as a configuration that overrides it has it, or nil when the configuration lacks every
  /// value.
  func overridden(by override: Manifest.VariationOverride) -> Self? {
    var copy = self
    copy.values = values.filter { !override.absent.contains($0.name) }.map { value in
      var value = value
      value.label = override.labels[value.name] ?? value.label
      return value
    }
    switch override.baseline {
      case .unchanged: break
      case .removed: copy.baseline = nil
      case .replaced(let baseline): copy.baseline = baseline
    }
    return copy.values.isEmpty ? nil : copy
  }

  struct Value: Sendable {
    let name: String
    var label: String
    let implies: VariationValues
    let effectivity: [Effectivity]

    var namesModification: Bool { effectivity.contains { !$0.modifications.isEmpty } }

    init(name: String, entry: Manifest.Variation.Value) {
      self.name = name
      label = entry.label
      implies = entry.implies
      effectivity = entry.effectivity
    }
  }
}

/// A variation axis with one of its values.
struct AxisPair: Hashable, Sendable {
  let axis: String
  let value: String
}
