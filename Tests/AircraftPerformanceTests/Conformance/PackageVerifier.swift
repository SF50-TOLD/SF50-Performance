import Foundation

@testable import AircraftPerformance

/// Runs every check a package's tables declare, as Data-Extraction's `verification.py` does: worked
/// examples evaluated through the reader, orderings compared at shared cells or evaluated over a grid,
/// and grid checks on a table's cells.
struct PackageVerifier {
  private static let relativeEpsilon = 1e-9
  private static let examplesShown = 3

  /// How many of the rows at a table's edge the extrapolation sweep reads beyond.
  private static let extrapolationRows = 50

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

  private static func excludes(_ test: Test, _ values: [String: Double]) -> Bool {
    switch test {
      case .anyOf(let terms): terms.allSatisfy { excludes($0, values) }
      case .selected: false
      case let .predicate(variable, comparison, value):
        values[variable].map { !comparison.holds($0, value) } ?? false
    }
  }

  private static func spread(_ rows: [[Double]]) -> [[Double]] {
    let stride = max(1, rows.count / extrapolationRows)
    return Swift.stride(from: 0, to: rows.count, by: stride).map { rows[$0] }
  }

  /// Every failure of the declared checks.
  func failures() -> [String] {
    package.tables.flatMap { table in
      (manifest.tables[table.key]?.checks ?? []).flatMap { check in run(check, table: table) }
    }
  }

  /// Every printed cell, and every cell a grid read takes for inputs between printed values, at which
  /// a table's equation lies further from it than the table's `residuals.json` entry records, in each
  /// configuration that reads the table.
  func understatedEquations() -> [String] {
    package.tables.filter { $0.equation != nil }.flatMap { table in
      package.configurationsReading(table).flatMap { configuration in
        failures("residuals", table: table, configuration: configuration) { () throws(Refusal) in
          try understated(table, configuration: configuration)
        }
      }
    }
  }

  /// Every equation-read table read one printed step beyond each edge of each input, from up to
  /// ``extrapolationRows`` of the rows at that edge, and a printed span beyond the edge where each
  /// input improves performance, all at once, with the inputs its identity needs beyond its own set
  /// to neutral values: each read must give a finite value, refuse as outside the envelope or beyond
  /// an operating limit, or find no table because the table's own `where` excludes the point; the
  /// table's own equation may refuse only beyond an edge where an input doesn't improve performance;
  /// and some read of each table must reach its equation, unless every read is beyond a limit. A
  /// table with no input that prints a step is read at its printed rows instead.
  func extrapolations() -> Extrapolations {
    var result = Extrapolations()
    let neutral = neutralInputs()
    for table in package.tables where table.equation != nil {
      let probes: [Probe]
      do {
        let swept = try extrapolatedPoints(table)
        result.notSwept += swept.unswept.map { "\(table.key): \($0)" }
        probes =
          try swept.probes.isEmpty ? printedProbes(table) : swept.probes + improvingCorners(table)
      } catch {
        result.failures.append("\(table.key): \(error.message)")
        continue
      }
      let equation = table.equation ?? table.key
      for configuration in package.configurationsReading(table) {
        var reached = false
        var limited = 0
        for probe in probes {
          let place =
            "\(table.key) in \(configuration) at \(PackageTable.cellText(table.inputs, probe.point))"
          do {
            let reading = try read(
              table,
              at: Dictionary(uniqueKeysWithValues: zip(table.inputs, probe.point)),
              configuration: configuration,
              neutral: neutral
            )
            reached = reached || reading.equations[table.key] != nil
            if reading.value.isFinite || (reading.value.isInfinite && !table.unbounded.isEmpty) {
              result.values += 1
              if reading.equations.values.contains(where: { !$0.clamped.isEmpty }) {
                result.clamped += 1
              }
            } else {
              result.failures.append("\(place): \(reading.value)")
            }
          } catch  where error.kind.isOutsideEnvelope {
            let ownEquation = error.message.contains(equation)
            reached = reached || ownEquation
            guard probe.mayRefuse || !ownEquation else {
              result.failures.append("\(place): refused where it improves performance: \(error)")
              continue
            }
            result.guarded += 1
          } catch  where error.kind.isLimit {
            limited += 1
          } catch  where error.kind == .noData && excludes(table, probe.point) {
            result.unpublished += 1
          } catch {
            result.failures.append("\(place): \(error.message)")
          }
        }
        result.limited += limited
        if !reached, limited < probes.count {
          result.failures.append("\(table.key) in \(configuration): no read reached its equation")
        }
      }
    }
    return result
  }

  /// Whether the table's own `where` is false at the point, by a test of the table's own inputs.
  private func excludes(_ table: PackageTable, _ point: [Double]) -> Bool {
    let values = Dictionary(uniqueKeysWithValues: zip(table.inputs, point))
    return table.where.contains { Self.excludes($0, values) }
  }

  /// A read of a table's identity at the inputs, which stand in for any the package produces itself,
  /// supplying each other input it asks for from `neutral`.
  private func read(
    _ table: PackageTable,
    at inputs: [String: Double],
    configuration: String,
    neutral: [String: Double]
  ) throws(Refusal) -> Reading {
    var inputs = inputs
    while true {
      do {
        return try package.read(
          table.identity,
          inputs: inputs,
          choices: table.conditions,
          configuration: configuration,
          modifiers: false,
          given: inputs.filter { package.identities.contains($0.key) },
          preference: .equationOnly
        )
      } catch  where error.kind == .invalid {
        let quoted = error.message.split(separator: "\"")
        guard error.message.hasPrefix("The calculation needs an input"), quoted.count > 1,
          let value = neutral[String(quoted[1])], inputs[String(quoted[1])] == nil
        else { throw error }
        inputs[String(quoted[1])] = value
      }
    }
  }

  /// Values for the inputs a table doesn't itself give: ordinary conditions, and otherwise the middle
  /// of the range the package prints the variable over.
  private func neutralInputs() -> [String: Double] {
    var ranges = [String: ClosedRange<Double>]()
    for table in package.tables {
      guard let rows = try? table.rows() else { continue }
      for (index, name) in table.inputs.enumerated() where table.categorical[name] == nil {
        let values = rows.map { $0.point[index] }
        guard let low = values.min(), let high = values.max() else { continue }
        ranges[name] =
          min(
            low,
            ranges[name]?.lowerBound ?? low
          )...max(
            high,
            ranges[name]?.upperBound ?? high
          )
      }
    }
    let middles = ranges.mapValues { ($0.lowerBound + $0.upperBound) / 2 }
    let ordinary = [
      "temperature": 15, "tailwind": 0, "headwind": 0, "slope": 0, "gust-factor": 0
    ].mapValues(Double.init)
    return middles.merging(ordinary) { $1 }
  }

  /// Points one printed step beyond each numeric input's least and greatest printed values, at up to
  /// ``extrapolationRows`` of the rows printed there, and the inputs that print one value and so have
  /// no step.
  private func extrapolatedPoints(_ table: PackageTable) throws(Refusal)
    -> (probes: [Probe], unswept: [String])
  {
    let rows = try table.rows().map(\.point)
    let numeric = table.inputs.indices.filter { table.categorical[table.inputs[$0]] == nil }
    let stepped = numeric.filter { index in Set(rows.map { $0[index] }).count > 1 }
    let probes = stepped.flatMap { index -> [Probe] in
      let values = Set(rows.map { $0[index] }).sorted()
      let edges: [(Double, Double, Refusal.Side)] = [
        (values[0], values[0] - (values[1] - values[0]), .below),
        (values[values.count - 1], 2 * values[values.count - 1] - values[values.count - 2], .above)
      ]
      return edges.flatMap { edge, beyond, side in
        Self.spread(rows.filter { $0[index] == edge }).map { row in
          var point = row
          point[index] = beyond
          return Probe(point: point, sides: [table.inputs[index]: side])
        }
      }
    }
    let unswept = numeric.filter { !stepped.contains($0) }.map { table.inputs[$0] }
    return (probes, unswept)
  }

  /// Reads at up to ``extrapolationRows`` of the table's printed rows.
  private func printedProbes(_ table: PackageTable) throws(Refusal) -> [Probe] {
    Self.spread(try table.rows().map(\.point)).map { Probe(point: $0, sides: [:]) }
  }

  /// The printed rows with every numeric input that has a side that improves performance moved a
  /// printed span beyond its printed values on that side, with the side each lies beyond.
  private func improvingCorners(_ table: PackageTable) throws(Refusal) -> [Probe] {
    let rows = try table.rows().map(\.point)
    func move(_ index: Int) -> (index: Int, beyond: Double, side: Refusal.Side)? {
      let name = table.inputs[index]
      let values = rows.map { $0[index] }
      guard table.categorical[name] == nil, let first = values.min(), let last = values.max(),
        first < last, let worsensAbove = Vocabulary.worsens(name, toward: .above)
      else { return nil }
      return worsensAbove ? (index, 2 * first - last, .below) : (index, 2 * last - first, .above)
    }
    let moves = table.inputs.indices.compactMap(move)
    guard moves.count > 1 else { return [] }
    let sides = Dictionary(uniqueKeysWithValues: moves.map { (table.inputs[$0.index], $0.side) })
    let corners = Set(rows.map { row in moves.reduce(into: row) { $0[$1.index] = $1.beyond } })
    return corners.map { Probe(point: $0, sides: sides) }
  }

  private func understated(_ table: PackageTable, configuration: String) throws(Refusal) -> [String]
  {
    guard let name = table.equation else { return [] }
    let equation = try package.equation(name, configuration: configuration)
    let residual = try package.residual(table)
    var errors = [Double]()
    for (point, printed) in try table.rows() {
      let values = Dictionary(uniqueKeysWithValues: zip(table.inputs, point))
      errors.append(try equation.value(values) - printed)
    }
    for point in try betweenCells(table) where !table.isBoolean {
      guard let printed = try? table.lookup(point, mode: .grid) else { continue }
      let gridded = try table.gridPoint(point)
      guard try table.edgePoint(gridded) == gridded else { continue }
      let values = Dictionary(uniqueKeysWithValues: zip(table.inputs, gridded))
      errors.append(try equation.value(values) - printed)
    }
    let below = max(0, -(errors.min() ?? 0))
    let above = max(0, errors.max() ?? 0)
    var messages = [
      ("below", below, residual.maxUnderprediction), ("above", above, residual.maxOverprediction)
    ].compactMap { side, error, recorded in
      Self.isBeyond(error, 0, tolerance: recorded)
        ? "\(name) lies up to \(error) \(side) a printed cell, beyond the \(recorded) recorded"
        : nil
    }
    let wrong = errors.filter { $0 != 0 }.count
    if let misclassified = residual.misclassified, wrong > misclassified {
      messages.append(
        "\(name) misclassifies \(wrong) printed cells, beyond the \(misclassified) recorded"
      )
    }
    return messages
  }

  /// Each printed row with every numeric input moved halfway toward the printed value below it.
  private func betweenCells(_ table: PackageTable) throws(Refusal) -> [[Double]] {
    let rows = try table.rows().map(\.point)
    let axes = table.inputs.indices.map { index in Set(rows.map { $0[index] }).sorted() }
    return rows.map { point in
      point.indices.map { index in
        guard table.categorical[table.inputs[index]] == nil,
          let below = axes[index].last(where: { $0 < point[index] })
        else { return point[index] }
        return (below + point[index]) / 2
      }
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

  /// A point to read, and the inputs it lies beyond the printed values of, with the side of each.
  private struct Probe {
    var point: [Double]
    var sides: [String: Refusal.Side]

    /// Whether the table's equation may refuse here: beyond an edge where an input doesn't improve
    /// performance.
    var mayRefuse: Bool {
      sides.contains { Vocabulary.worsens($0.key, toward: $0.value) != false }
    }
  }

  /// What ``extrapolations()`` found.
  struct Extrapolations {
    var failures = [String]()

    /// How many reads gave a value.
    var values = 0

    /// Of those, how many were read short of the input.
    var clamped = 0

    /// How many refused as outside the envelope, as a fit guard does.
    var guarded = 0

    /// How many refused as beyond an operating limit.
    var limited = 0

    /// How many refused because the table's own `where` excludes the point and no other table gives
    /// the identity there.
    var unpublished = 0

    /// The numeric inputs, as `table: input`, that print one value, so that no read lies a step
    /// beyond them.
    var notSwept = [String]()
  }
}

extension Refusal.Kind {
  fileprivate var isOutsideEnvelope: Bool {
    if case .outsideEnvelope = self { return true }
    return false
  }

  fileprivate var isLimit: Bool {
    if case .limit = self { return true }
    return false
  }
}
