import Foundation

@testable import AircraftPerformance

/// Runs every check a package's tables declare, as Data-Extraction's `verification.py` does: worked
/// examples evaluated through the reader, orderings compared at shared cells or evaluated over a grid,
/// and grid checks on a table's cells.
struct PackageVerifier {
  private static let relativeEpsilon = 1e-9
  private static let examplesShown = 3

  let package: PerformancePackage
  let manifest: Manifest

  init(directory: URL) throws {
    let data = try Data(contentsOf: directory.appending(path: "manifest.json"))
    manifest = try JSONDecoder().decode(Manifest.self, from: data)
    package = try PerformancePackage(
      root: directory,
      manifest: manifest,
      selectingUnextracted: true
    )
  }

  /// Whether a value differs from the expected one by more than the tolerance, allowing for
  /// floating-point noise.
  static func isBeyond(_ value: Double, _ expected: Double, tolerance: Double) -> Bool {
    abs(value - expected) - tolerance > relativeEpsilon * max(abs(value), abs(expected), 1)
  }

  private static func product(_ lists: [[Double]]) -> [[Double]] {
    lists.reduce(into: [[]]) { partial, list in
      partial = partial.flatMap { prefix in list.map { prefix + [$0] } }
    }
  }

  /// Every failure of the declared checks.
  func failures() -> [String] {
    package.tables.flatMap { table in
      (manifest.tables[table.key]?.checks ?? []).flatMap { check in run(check, table: table) }
    }
  }

  private func run(_ check: Manifest.Check, table: PackageTable) -> [String] {
    switch check {
      case .workedExample(let example):
        return perConfiguration(table, kind: "worked-example") { configuration in
          let documents = package.configurationDocuments[configuration] ?? []
          let refusedWith = Set(example.refusedWith ?? [])
          let refused = !refusedWith.isEmpty && refusedWith.isSubset(of: documents)
          return workedExample(
            example,
            table: table,
            configuration: configuration,
            refused: refused
          )
        }
      case .ordering(let ordering):
        return perConfiguration(table, kind: "ordering") { configuration throws(Refusal) in
          try self.ordering(ordering, table: table, configuration: configuration)
        }
      case .grid(let grid):
        return failures("grid", table: table, configuration: nil) { () throws(Refusal) in
          try self.grid(grid, table: table)
        }
      case .printed(let printed):
        return failures("printed", table: table, configuration: nil) { () throws(Refusal) in
          try self.printed(printed, table: table)
        }
      case .unknown(let type):
        return ["\(table.key): unknown check type \(type)"]
    }
  }

  private func perConfiguration(
    _ table: PackageTable,
    kind: String,
    messages: (String) throws(Refusal) -> [String]
  ) -> [String] {
    let configurations = package.configurationsReading(table)
    guard !configurations.isEmpty else {
      return ["\(table.key): \(kind): no configuration reads this table"]
    }
    return configurations.flatMap { configuration in
      failures(kind, table: table, configuration: configuration) { () throws(Refusal) in
        try messages(configuration)
      }
    }
  }

  private func failures(
    _ kind: String,
    table: PackageTable,
    configuration: String?,
    messages: () throws(Refusal) -> [String]
  ) -> [String] {
    let place = configuration.map { " in \($0)" } ?? ""
    do {
      return try messages().map { "\(table.key): \(kind)\(place): \($0)" }
    } catch {
      return ["\(table.key): \(kind)\(place): \(error.message)"]
    }
  }

  private func workedExample(
    _ example: Manifest.Check.WorkedExample,
    table: PackageTable,
    configuration: String,
    refused: Bool
  ) -> [String] {
    let choices = table.conditions.merging(example.conditions) { $1 }
    let mode: ReadMode = example.mode == "grid" ? .grid : .interpolate
    let embodied = example.embodied.map(Set.init)
    var messages = [String]()
    for (identity, printed) in example.expected.sorted(by: { $0.key < $1.key }) {
      let value: Double
      do {
        if let start = example.start, !start.isEmpty {
          value = try package.segment(
            identity,
            inputs: example.inputs,
            start: start,
            choices: choices,
            configuration: configuration,
            mode: mode,
            modifiers: example.modifiers,
            embodied: embodied,
            given: example.given ?? [:]
          )
        } else {
          value = try package.evaluate(
            identity,
            inputs: example.inputs,
            choices: choices,
            configuration: configuration,
            mode: mode,
            modifiers: example.modifiers,
            embodied: embodied,
            given: example.given ?? [:]
          )
        }
      } catch {
        if case .limit = error.kind {
          if !refused { messages.append("\(identity): \(error.message)") }
        } else if error.isWantOfData {
          if example.unpublished == nil { messages.append("\(identity): \(error.message)") }
        } else {
          messages.append("\(identity): \(error.message)")
        }
        continue
      }
      if refused {
        messages.append(
          "\(identity) is \(value.formatted) at the inputs of \(example.source), which a limit must refuse here"
        )
        continue
      }
      if example.unpublished != nil {
        messages.append(
          "\(identity) is \(value.formatted) at the inputs of \(example.source), which are declared unpublished"
        )
        continue
      }
      let comparison =
        "\(identity) is \(value) where \(example.source) prints \(printed.formatted) (tolerance \(example.tolerance.formatted))"
      let missed = Self.isBeyond(value, printed, tolerance: example.tolerance)
      if example.unreproduced == nil, missed {
        messages.append(comparison)
      } else if example.unreproduced != nil, !missed {
        messages.append("\(comparison), though the example is declared unreproduced")
      }
    }
    return messages
  }

  private func ordering(
    _ check: Manifest.Check.Ordering,
    table: PackageTable,
    configuration: String
  ) throws(Refusal) -> [String] {
    if let over = check.over {
      return evaluatedOrdering(check, over: over, table: table, configuration: configuration)
    }
    let selection: VariationValues
    let lower: PackageTable?
    let upper: PackageTable?
    do {
      selection = try Selection.resolve(package.variations, choices: table.conditions)
      lower = try selected(configuration, identity: check.lower, selection: selection, table: table)
      upper = try selected(configuration, identity: check.upper, selection: selection, table: table)
    } catch  where error.isSelection {
      return [error.message]
    }
    guard let lower, let upper else {
      return ["no table gives \(lower == nil ? check.lower : check.upper) under \(selection)"]
    }
    guard Set(lower.inputs) == Set(upper.inputs) else {
      return [
        "\(lower.key) and \(upper.key) share no cells: their inputs are \(lower.inputs) and \(upper.inputs)"
      ]
    }
    let order = lower.inputs.compactMap { upper.inputs.firstIndex(of: $0) }
    let lowerCells = try lower.cellValues()
    let upperCells = Dictionary(
      try upper.cellValues().map { point, value in (order.map { point[$0] }, value) }
    ) { first, _ in first }
    let shared = lowerCells.keys.filter { upperCells[$0] != nil }
    var messages = [String]()
    if shared.isEmpty { messages.append("\(lower.key) and \(upper.key) share no cells") }
    let violations = shared.filter { (lowerCells[$0] ?? 0) > (upperCells[$0] ?? 0) }
    if !violations.isEmpty {
      let examples = violations.prefix(Self.examplesShown).map {
        "\(PackageTable.cellText(lower.inputs, $0)): \(lowerCells[$0] ?? 0) > \(upperCells[$0] ?? 0)"
      }
      messages.append(
        "\(check.lower) exceeds \(check.upper) at \(violations.count) of \(shared.count) shared cells, e.g. \(examples.joined(separator: "; "))"
      )
    }
    return messages
  }

  private func selected(
    _ configuration: String,
    identity: String,
    selection: VariationValues,
    table: PackageTable
  ) throws(Refusal) -> PackageTable? {
    do {
      return try package.select(
        configuration: configuration,
        identity: identity,
        selection: selection
      )
    } catch  where error.kind == .ambiguousSelection {
      return try package.select(
        configuration: configuration,
        identity: identity,
        selection: selection
      ) { candidate throws(Refusal) in
        try holdsAtCells(candidate.where, table: table, selection: selection)
      }
    }
  }

  private func holdsAtCells(
    _ tests: [Test],
    table: PackageTable,
    selection: VariationValues
  ) throws(Refusal) -> Bool {
    let points = try table.cellValues().keys
    for test in tests {
      switch test {
        case let .predicate(variable, comparison, value):
          guard let index = table.inputs.firstIndex(of: variable) else { continue }
          if !points.allSatisfy({ comparison.holds($0[index], value) }) { return false }
        case .anyOf(let terms):
          let selections = terms.compactMap { term -> (String, String)? in
            if case let .selected(axis, value) = term { return (axis, value) }
            return nil
          }
          guard selections.count == terms.count else { continue }
          if !selections.contains(where: { selection[$0.0] == $0.1 }) { return false }
        case .selected:
          continue
      }
    }
    return true
  }

  private func evaluatedOrdering(
    _ check: Manifest.Check.Ordering,
    over: [String: [Double]],
    table: PackageTable,
    configuration: String
  ) -> [String] {
    let choices = table.conditions.merging(check.conditions ?? [:]) { $1 }
    let embodied = check.embodied.map(Set.init)
    let names = over.keys.sorted()
    var compared = 0
    var violations = [([String: Double], Double, Double)]()
    for point in Self.product(names.map { over[$0] ?? [] }) {
      let inputs = Dictionary(uniqueKeysWithValues: zip(names, point))
      guard
        let lower = try? package.evaluate(
          check.lower,
          inputs: inputs,
          choices: choices,
          configuration: configuration,
          embodied: embodied
        ),
        let upper = try? package.evaluate(
          check.upper,
          inputs: inputs,
          choices: choices,
          configuration: configuration,
          embodied: embodied
        )
      else { continue }
      compared += 1
      if lower > upper, Self.isBeyond(lower, upper, tolerance: 0) {
        violations.append((inputs, lower, upper))
      }
    }
    var messages = [String]()
    if compared == 0 {
      messages.append(
        "\(check.lower) and \(check.upper) have no value together at any point of the grid"
      )
    }
    if !violations.isEmpty {
      let examples = violations.prefix(Self.examplesShown).map { inputs, lower, upper in
        "\(inputs.sorted { $0.key < $1.key }): \(lower) > \(upper)"
      }
      messages.append(
        "\(check.lower) exceeds \(check.upper) at \(violations.count) of \(compared) points, e.g. \(examples.joined(separator: "; "))"
      )
    }
    return messages
  }

  private func printed(
    _ check: Manifest.Check.Printed,
    table: PackageTable
  ) throws(Refusal) -> [String] {
    let byKey = Dictionary(uniqueKeysWithValues: package.tables.map { ($0.key, $0) })
    let named = check.tables.map { byKey["\(table.document)/\($0)"] }
    let missing = zip(check.tables, named).filter { $0.1 == nil }.map(\.0)
    guard missing.isEmpty else { return ["names tables its document doesn't hold: \(missing)"] }
    let others = named.compactMap(\.self)
    let unlike = others.filter { $0.inputs != table.inputs }.map(\.path)
    guard unlike.isEmpty else {
      return ["names tables whose inputs aren't its own \(table.inputs): \(unlike)"]
    }
    var messages = [String]()
    let cells = try table.cellValues()
    let answers = Set(cells.values).subtracting([0, 1]).sorted()
    if !answers.isEmpty {
      messages.append("answers \(answers), which are neither yes (1) nor no (0)")
    }
    var sets = [Set<[Double]>]()
    for other in others { sets.append(Set(try other.cellValues().keys)) }
    let everywhere = sets.dropFirst().reduce(sets.first ?? []) { $0.intersection($1) }
    let anywhere = sets.reduce(into: Set<[Double]>()) { $0.formUnion($1) }
    let wrong = cells.keys
      .filter { point in
        let value = cells[point]
        return (value == 1 && !everywhere.contains(point))
          || (value == 0 && anywhere.contains(point))
      }
      .sorted { $0.lexicographicallyPrecedes($1) }
    if !wrong.isEmpty {
      let examples = wrong.prefix(Self.examplesShown).map {
        PackageTable.cellText(table.inputs, $0)
      }
      messages.append(
        "\(wrong.count) cells don't answer whether the tables print them, e.g. \(examples.joined(separator: "; "))"
      )
    }
    let unrecorded = anywhere.subtracting(cells.keys).sorted { $0.lexicographicallyPrecedes($1) }
    if let first = unrecorded.first {
      messages.append(
        "\(unrecorded.count) printed cells aren't among its cells, e.g. \(PackageTable.cellText(table.inputs, first))"
      )
    }
    return messages
  }

  private func grid(_ check: Manifest.Check.Grid, table: PackageTable) throws(Refusal) -> [String] {
    var messages = [String]()
    let points = try table.rows().map(\.point)
    let axes = check.axes ?? [:]
    let unknown = Set(axes.keys).subtracting(table.inputs).sorted()
    guard unknown.isEmpty else {
      return ["the grid names \(unknown), which aren't inputs of the table"]
    }
    let cells = check.cells ?? []
    if let malformed = cells.first(where: { Set($0.keys) != Set(table.inputs) }) {
      return ["off-grid cells must give every input of the table, e.g. \(malformed)"]
    }
    let offGrid = Set(cells.map { cell in table.inputs.map { cell[$0] ?? .nan } })
    let onGrid = points.filter { !offGrid.contains($0) }
    for (index, name) in table.inputs.enumerated() {
      guard let values = axes[name] else { continue }
      let stray = Set(onGrid.map { $0[index] }).subtracting(values).sorted()
      if !stray.isEmpty {
        messages.append("\(name) is printed at \(stray), which the grid doesn't list")
      }
    }
    if check.complete {
      let values = table.inputs.enumerated().map { index, name in
        (axes[name] ?? Array(Set(onGrid.map { $0[index] }))).sorted()
      }
      let printed = Set(points)
      let missing = Self.product(values).filter { !printed.contains($0) }
      if !missing.isEmpty {
        let examples = missing.prefix(Self.examplesShown).map {
          PackageTable.cellText(table.inputs, $0)
        }
        messages.append(
          "\(missing.count) grid points have no cell, e.g. \(examples.joined(separator: "; "))"
        )
      }
      let blankOffGrid = offGrid.subtracting(printed)
      if let first = blankOffGrid.first {
        messages.append(
          "\(blankOffGrid.count) off-grid cells are blank, e.g. \(PackageTable.cellText(table.inputs, first))"
        )
      }
    }
    return messages
  }
}
