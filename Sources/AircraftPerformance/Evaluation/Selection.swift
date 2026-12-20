/// Resolves chosen variation values into a complete selection, as Data-Extraction's
/// `docs/data-package.md` specifies under "Variations".
enum Selection {
  /// The chosen values, the values they imply, and each other axis's baseline.
  ///
  /// An axis that another unset axis's baseline implies a value for takes that value rather than its
  /// own baseline, whatever order the axes are declared in.
  static func resolve(
    _ variations: [String: Variation],
    choices: VariationValues
  ) throws(Refusal) -> VariationValues {
    var resolved = VariationValues()
    try choose(variations, &resolved, choices.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    while true {
      let pending = variations.keys.sorted().filter {
        resolved[$0] == nil && variations[$0]?.baseline != nil
      }
      guard let first = pending.first else { break }
      var implied = Set<String>()
      for name in pending {
        guard let baseline = variations[name]?.baseline else { continue }
        implied.formUnion(try implications(variations, axis: name, value: baseline).keys)
      }
      let name = pending.first { !implied.contains($0) } ?? first
      guard let baseline = variations[name]?.baseline else { continue }
      try choose(variations, &resolved, [(name, baseline)])
    }
    return resolved
  }

  /// Everything one value implies on other axes, directly or through what it implies.
  private static func implications(
    _ variations: [String: Variation],
    axis: String,
    value: String
  ) throws(Refusal) -> VariationValues {
    var found = VariationValues()
    guard let variation = variations[axis] else { return found }
    var pending = Array(try variation.value(value).implies)
    while let (other, value) = pending.popLast() {
      guard let otherVariation = variations[other], found[other] == nil, other != axis else {
        continue
      }
      found[other] = value
      pending.append(contentsOf: try otherVariation.value(value).implies)
    }
    return found
  }

  /// Adds `choices` and everything they imply to `resolved`.
  private static func choose(
    _ variations: [String: Variation],
    _ resolved: inout VariationValues,
    _ choices: [(String, String)]
  ) throws(Refusal) {
    var pending = choices[...]
    while let (axis, name) = pending.popFirst() {
      guard let variation = variations[axis] else {
        throw Refusal(
          .unknownSelection,
          "No variation \(axis.debugDescription); choose from \(variations.keys.sorted())"
        )
      }
      let value = try variation.value(name)
      if let existing = resolved[axis] {
        guard existing == name else {
          throw Refusal(
            .contradictorySelection,
            "\(axis) is both \(existing.debugDescription) and \(name.debugDescription)"
          )
        }
        continue
      }
      if let reason = value.unsupported {
        throw Refusal(.unsupportedSelection, "\(axis)=\(name) is unsupported: \(reason)")
      }
      if let reason = value.unextracted {
        throw Refusal(.unextractedSelection, "\(axis)=\(name) is not in the package: \(reason)")
      }
      resolved[axis] = name
      pending.append(
        contentsOf: value.implies.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
      )
    }
  }
}
