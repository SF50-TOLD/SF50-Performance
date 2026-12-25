extension PerformancePackage {
  /// The units each identity may have: its tables', its solutions' input's, those of the target
  /// modifiers produce it from, unless one always replaces that target's result, of the tables whose
  /// results replace it, and those its combinations give it.
  static func units(
    tables: [PackageTable],
    modifiers: [Modifier],
    combinations: [Combination],
    solutions: [Solution],
    variables: [String: VariableDeclaration]
  ) -> [String: Set<String>] {
    var units = [String: Set<String>]()
    for table in tables { units[table.identity, default: []].insert(table.unit) }
    for solution in solutions {
      units[solution.produces, default: []].formUnion(variables[solution.variable]?.units ?? [])
    }
    let produced = Set(units.keys)
      .union(modifiers.compactMap(\.produces))
      .union(combinations.map(\.produces))
    for name in Set(combinations.flatMap(\.of)).subtracting(produced) {
      units[name, default: []].formUnion(variables[name]?.units ?? [])
    }
    propagate(&units, modifiers: modifiers, combinations: combinations)
    return units
  }

  /// The names whose percentages are slopes: the runway's slope, the identities whose own quantity or
  /// whose tables' is a climb gradient, and what the package produces from any of them.
  ///
  /// - Parameter units: What ``units(tables:modifiers:combinations:solutions:variables:)`` gives for
  ///   the same declarations.
  static func slopes(
    tables: [PackageTable],
    modifiers: [Modifier],
    combinations: [Combination],
    solutions: [Solution],
    units: [String: Set<String>]
  ) -> Set<String> {
    let gradient = Identity.climbClimbGradient.quantity
    var slopes: Set = [Variable.slope.rawValue]
    slopes.formUnion(units.keys.filter { Identity(rawValue: $0).quantity == gradient })
    slopes.formUnion(tables.filter { $0.quantity == gradient }.map(\.identity))
    slopes.formUnion(solutions.filter { slopes.contains($0.variable) }.map(\.produces))
    propagate(&slopes, modifiers: modifiers, combinations: combinations, units: units)
    return slopes
  }

  /// Adds the identities produced from slopes that are slopes themselves, until none is added.
  private static func propagate(
    _ slopes: inout Set<String>,
    modifiers: [Modifier],
    combinations: [Combination],
    units: [String: Set<String>]
  ) {
    let replaced = replacedResults(modifiers)
    var known = 0
    repeat {
      known = slopes.count
      for modifier in modifiers
      where !slopes.isDisjoint(with: sources(of: modifier, replaced: replaced)) {
        if let produces = modifier.produces { slopes.insert(produces) }
      }
      for combination in combinations where isSlope(combination, of: slopes, units) {
        slopes.insert(combination.produces)
      }
    } while slopes.count > known
  }

  /// Whether a combination's result is a slope: one compared with its other operands, added to or
  /// subtracted from them, or one scaled by plain numbers, in a unit that states a slope.
  private static func isSlope(
    _ combination: Combination,
    of slopes: Set<String>,
    _ units: [String: Set<String>]
  ) -> Bool {
    let isNumber = { units[$0] == [Vocabulary.dimensionless] }
    let keepsSlope =
      switch combination.rule {
        case .min, .max, .sum, .difference: !slopes.isDisjoint(with: combination.of)
        case .product:
          combination.of.count(where: slopes.contains) == 1
            && combination.of.allSatisfy { slopes.contains($0) || isNumber($0) }
        case .ratio: slopes.contains(combination.of[0]) && isNumber(combination.of[1])
        case .trueAirspeed: false
      }
    return keepsSlope
      && resultUnits(combination, units).contains { PackageUnit(rawValue: $0).slope != nil }
  }

  /// Adds the units produced identities take from those they're made of, until none is added.
  private static func propagate(
    _ units: inout [String: Set<String>],
    modifiers: [Modifier],
    combinations: [Combination]
  ) {
    let replaced = replacedResults(modifiers)
    var known = 0
    repeat {
      known = units.values.reduce(0) { $0 + $1.count }
      for modifier in modifiers {
        guard let produces = modifier.produces else { continue }
        for source in sources(of: modifier, replaced: replaced) {
          units[produces, default: []].formUnion(units[source] ?? [])
        }
      }
      for combination in combinations {
        units[combination.produces, default: []].formUnion(resultUnits(combination, units))
      }
    } while units.values.reduce(0) { $0 + $1.count } > known
  }

  /// The produced identities that a table's result always replaces.
  private static func replacedResults(_ modifiers: [Modifier]) -> Set<String> {
    Set(modifiers.filter(\.alwaysReplaces).compactMap(\.produces))
  }

  /// The identities a modifier's product takes its unit from: its target, unless a table always
  /// replaces that one's result, and the table whose result it replaces it with.
  private static func sources(of modifier: Modifier, replaced: Set<String>) -> [String] {
    let target = modifier.produces.map(replaced.contains) == true ? nil : modifier.target
    let table = modifier.operation == .replace ? modifier.valueTable : nil
    return [target, table].compactMap(\.self)
  }

  /// The units a combination's result may have for the units each of its operands may have, those it
  /// refuses to combine and those that can't be inferred left out.
  private static func resultUnits(_ combination: Combination, _ units: [String: Set<String>])
    -> Set<String>
  {
    var choices = [[String?]([])]
    for identity in combination.of {
      choices = choices.flatMap { chosen in (units[identity] ?? []).map { chosen + [$0] } }
    }
    return Set(choices.compactMap { try? combination.resultUnit($0) })
  }
}
