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
      refusingUnextracted: false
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
  /// to neutral values: each read must give a finite value, refuse as outside the envelope, or find
  /// no equation because the table's own `where` excludes the point or a table without one takes its
  /// place there; the table's own equation may refuse only beyond an edge where an input doesn't
  /// improve performance; and some read of each table must reach its equation. A table with no input
  /// that prints a step is read at its printed rows instead.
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
      for configuration in package.configurationsReading(table) {
        sweep(table, at: probes, configuration: configuration, neutral: neutral, into: &result)
      }
    }
    return result
  }

  /// Every read of a table's equation beyond the printed values of the inputs its `extrapolation`
  /// bounds that isn't the equation's own value there, each input beyond its bound taken to it, in
  /// each configuration that reads the table. From every printed row, the inputs that improve
  /// performance are read halfway to their bounds, at them and past them, all at once, and at them
  /// with each other bound too.
  func misreadBounds() -> [String] {
    package.tables.filter { $0.equation != nil && !$0.extrapolation.isEmpty }.flatMap { table in
      package.configurationsReading(table).flatMap { configuration in
        failures("extrapolation", table: table, configuration: configuration) {
          () throws(Refusal) in
          try misread(table, configuration: configuration)
        }
      }
    }
  }

  /// Reads a table at each probe in a configuration, counting what the reads give in `result`.
  private func sweep(
    _ table: PackageTable,
    at probes: [Probe],
    configuration: String,
    neutral: [String: Double],
    into result: inout Extrapolations
  ) {
    var reached = false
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
        result.count(reading, of: table, at: place)
      } catch {
        let byEquation = refusesByEquation(error, table: table)
        reached = reached || byEquation
        if let failure = failure(
          error,
          of: table,
          at: probe,
          configuration: configuration,
          byEquation: byEquation
        ) {
          result.failures.append("\(place): \(failure)")
        } else {
          result.count(error)
        }
      }
    }
    if !reached {
      result.failures.append("\(table.key) in \(configuration): no read reached its equation")
    }
  }

  /// Whether a table's own equation refuses a read, as outside the envelope.
  private func refusesByEquation(_ refusal: Refusal, table: PackageTable) -> Bool {
    refusal.kind.isOutsideEnvelope && refusal.message.contains(table.equation ?? table.key)
  }

  /// Why a refusal at a probe is a failure, or nil where the probe may be refused so.
  private func failure(
    _ refusal: Refusal,
    of table: PackageTable,
    at probe: Probe,
    configuration: String,
    byEquation: Bool
  ) -> String? {
    if refusal.kind.isOutsideEnvelope {
      return byEquation && !probe.mayRefuse(in: table)
        ? "refused where it improves performance: \(refusal)" : nil
    }
    let isElsewhere =
      excludes(table, probe.point)
      || isSuperseded(table, at: probe.point, configuration: configuration)
    return refusal.kind == .noData && isElsewhere ? nil : refusal.message
  }

  /// Whether the table's own `where` is false at the point, by a test of the table's own inputs.
  private func excludes(_ table: PackageTable, _ point: [Double]) -> Bool {
    let values = Dictionary(uniqueKeysWithValues: zip(table.inputs, point))
    return table.where.contains { Self.excludes($0, values) }
  }

  /// Whether a table that takes this one's place in the configuration, and that names no equation to
  /// read, applies at the point as far as the table's own inputs tell.
  private func isSuperseded(
    _ table: PackageTable,
    at point: [Double],
    configuration: String
  ) -> Bool {
    let values = Dictionary(uniqueKeysWithValues: zip(table.inputs, point))
    return package.tables.contains { other in
      other.supersedes.contains(table.key) && other.equation == nil
        && package.configurationsReading(other).contains(configuration)
        && !other.where.contains { Self.excludes($0, values) }
    }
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
          choices: table.conditions.mapValues(VariationChoice.one),
          configuration: configuration,
          modifiers: false,
          given: inputs.filter { package.identityNames.contains($0.key) },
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
        first < last, let worsensAbove = table.conservative[name]?.worsens(toward: .above)
      else { return nil }
      return worsensAbove ? (index, 2 * first - last, .below) : (index, 2 * last - first, .above)
    }
    let moves = table.inputs.indices.compactMap(move)
    guard moves.count > 1 else { return [] }
    let sides = Dictionary(uniqueKeysWithValues: moves.map { (table.inputs[$0.index], $0.side) })
    let corners = Set(rows.map { row in moves.reduce(into: row) { $0[$1.index] = $1.beyond } })
    return corners.map { Probe(point: $0, sides: sides) }
  }

  private func misread(_ table: PackageTable, configuration: String) throws(Refusal) -> [String] {
    guard let name = table.equation else { return [] }
    let equation = try package.equation(name, configuration: configuration)
    let evaluation = try package.evaluation(
      inputs: [:],
      choices: [:],
      configuration: configuration,
      mode: .interpolate,
      modifiers: false,
      airframe: Airframe(),
      given: [:]
    )
    var messages = [String]()
    for point in try boundedPoints(table) {
      let bounded = table.withinBounds(point)
      let values = Dictionary(uniqueKeysWithValues: zip(table.inputs, bounded))
      let expected = try equation.value(values)
      let place = PackageTable.cellText(table.inputs, point)
      do throws(Refusal) {
        let read = try evaluation.equationValue(table, equation: name, point: point).value
        if Self.isBeyond(read, expected, tolerance: 0) {
          messages.append("\(read) at \(place), where \(name) gives \(expected)")
        }
      } catch {
        messages.append("refused at \(place), where \(name) gives \(expected): \(error.message)")
      }
    }
    return messages
  }

  /// The points ``misreadBounds()`` reads, less those where an input lies beyond the printed values
  /// on a side the table doesn't bound.
  private func boundedPoints(_ table: PackageTable) throws(Refusal) -> Set<[Double]> {
    let bounds = table.inputs.indices.flatMap { index in
      [Refusal.Side.below, .above].compactMap { side in
        table.extrapolationBound(input: index, side: side).map { (index, side, $0) }
      }
    }
    let improving = bounds.filter { index, side, _ in
      table.conservative[table.inputs[index]]?.worsens(toward: side) == false
    }
    let others = bounds.filter { bound in !improving.contains { $0 == bound } }
    let spans = try table.inputs.indices.map { index throws(Refusal) in
      try table.printedSpan(index)
    }
    var points = Set<[Double]>()
    for row in try table.rows().map(\.point) {
      let atBounds = improving.reduce(into: row) { $0[$1.0] = $1.2 }
      points.insert(atBounds)
      points.insert(zip(row, atBounds).map { ($0 + $1) / 2 })
      points.insert(
        improving.reduce(into: atBounds) { $0[$1.0] += $1.1 == .below ? -spans[$1.0] : spans[$1.0] }
      )
      for (index, _, bound) in others {
        var point = atBounds
        point[index] = bound
        points.insert(point)
      }
    }
    var bounded = Set<[Double]>()
    for point in points where try isBounded(point, of: table) { bounded.insert(point) }
    return bounded
  }

  /// Whether a point lies beyond the printed values, and only on sides the table bounds.
  private func isBounded(_ point: [Double], of table: PackageTable) throws(Refusal) -> Bool {
    let edge = try table.edgePoint(point)
    return point != edge
      && table.inputs.indices.allSatisfy { index in
        let side: Refusal.Side = point[index] < edge[index] ? .below : .above
        return point[index] == edge[index]
          || table.extrapolationBound(input: index, side: side) != nil
      }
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
        return perConfiguration(table, kind: "worked-example", conditions: example.conditions) {
          configuration in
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
        return perConfiguration(table, kind: "ordering", conditions: ordering.conditions ?? [:]) {
          configuration throws(Refusal) in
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
      case .monotonic(let monotonic):
        return perConfiguration(table, kind: "monotonic", conditions: monotonic.conditions ?? [:]) {
          configuration throws(Refusal) in
          try self.monotonic(monotonic, table: table, configuration: configuration)
        }
      case .unknown(let type):
        return ["\(table.key): unknown check type \(type)"]
    }
  }

  /// A check's failures in each configuration that reads the table and has an airframe with the
  /// table's conditions and the check's. A check no configuration can run is a failure itself.
  private func perConfiguration(
    _ table: PackageTable,
    kind: String,
    conditions: [String: String],
    messages: (String) throws(Refusal) -> [String]
  ) -> [String] {
    let reading = package.configurationsReading(table)
    guard !reading.isEmpty else {
      return ["\(table.key): \(kind): no configuration reads this table"]
    }
    let choices = table.conditions.merging(conditions) { $1 }
    let configurations = reading.filter { configuration in
      let ineffective = package.ineffectiveValues(in: configuration)
      return !choices.contains { ineffective.contains(AxisPair(axis: $0.key, value: $0.value)) }
    }
    guard !configurations.isEmpty else {
      return [
        "\(table.key): \(kind): no configuration reading this table has an airframe with \(choices)"
      ]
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

  /// Where a solution's identity less its target runs against its direction from one value of its
  /// variable it is read at to the next, at a point of the check's grid; some point must give it two
  /// values.
  private func monotonic(
    _ check: Manifest.Check.Monotonic,
    table: PackageTable,
    configuration: String
  ) throws(Refusal) -> [String] {
    guard let solution = package.solutions.first(where: { $0.name == check.solution }) else {
      return ["the package declares no solution \(check.solution)"]
    }
    let names = check.over.keys.sorted()
    var compared = 0
    var reversals = [String]()
    for values in Self.product(names.map { check.over[$0] ?? [] }) {
      let inputs = Dictionary(uniqueKeysWithValues: zip(names, values))
      guard
        let margins = try? margins(
          of: solution,
          at: inputs,
          for: check,
          table: table,
          configuration: configuration
        )
      else { continue }
      if margins.count > 1 { compared += 1 }
      for (low, high) in zip(margins, margins.dropFirst())
      where solution.reverses(from: low.margin, to: high.margin) {
        reversals.append(
          "\(PackageTable.cellText(names, values)): from \(solution.variable) \(low.at.formatted) to \(high.at.formatted)"
        )
      }
    }
    var messages = [String]()
    if compared == 0 {
      messages.append("\(solution.name) has fewer than two values at every point of the grid")
    }
    if !reversals.isEmpty {
      let examples = reversals.prefix(Self.examplesShown).joined(separator: "; ")
      messages.append(
        "\(solution.identity) isn't \(solution.direction.rawValue) for \(solution.name) between \(reversals.count) pairs of values, e.g. \(examples)"
      )
    }
    return messages
  }

  /// A solution's identity less its target at the inputs, at each value of its variable it is read at
  /// that gives one.
  private func margins(
    of solution: Solution,
    at inputs: [String: Double],
    for check: Manifest.Check.Monotonic,
    table: PackageTable,
    configuration: String
  ) throws(Refusal) -> [(at: Double, margin: Double)] {
    let evaluation = try package.evaluation(
      inputs: inputs,
      choices: table.conditions.merging(check.conditions ?? [:]) { $1 }
        .mapValues(VariationChoice.one),
      configuration: configuration,
      mode: .interpolate,
      modifiers: true,
      airframe: Airframe(
        model: check.model,
        serial: check.serial,
        modelYear: check.modelYear,
        embodied: check.embodied.map { Set($0.map(ModificationID.init(rawValue:))) }
      ),
      given: [:]
    )
    return try evaluation.margins(of: solution).compactMap { at, margin in
      margin.map { (at: at, margin: $0) }
    }
  }

  private func workedExample(
    _ example: Manifest.Check.WorkedExample,
    table: PackageTable,
    configuration: String,
    refused: Bool
  ) -> [String] {
    example.expected.sorted { $0.key < $1.key }.compactMap { identity, printed -> String? in
      do throws(Refusal) {
        let value = try evaluated(
          identity,
          of: example,
          table: table,
          configuration: configuration
        )
        return problem(with: value, printed: printed, of: example, refused: refused)
          .map { "\(identity) is \($0)" }
      } catch {
        return isExpected(error, of: example, refused: refused)
          ? nil : "\(identity): \(error.message)"
      }
    }
  }

  private func evaluated(
    _ identity: String,
    of example: Manifest.Check.WorkedExample,
    table: PackageTable,
    configuration: String
  ) throws(Refusal) -> Double {
    let choices = table.conditions.merging(example.conditions) { $1 }
      .mapValues(VariationChoice.one)
    let mode: ReadMode = example.mode == "grid" ? .grid : .interpolate
    let airframe = Airframe(
      model: example.model,
      serial: example.serial,
      modelYear: example.modelYear,
      embodied: example.embodied.map { Set($0.map(ModificationID.init(rawValue:))) }
    )
    if let start = example.start, !start.isEmpty {
      return try package.segment(
        identity,
        inputs: example.inputs,
        start: example.inputs.merging(start) { $1 },
        choices: choices,
        configuration: configuration,
        mode: mode,
        modifiers: example.modifiers,
        airframe: airframe,
        given: example.given ?? [:]
      )
    }
    return try package.evaluate(
      identity,
      inputs: example.inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      modifiers: example.modifiers,
      airframe: airframe,
      given: example.given ?? [:]
    )
  }

  /// Whether an example is declared to be refused so: by a limit, or for want of data where the
  /// manual publishes none.
  private func isExpected(
    _ refusal: Refusal,
    of example: Manifest.Check.WorkedExample,
    refused: Bool
  ) -> Bool {
    if case .limit = refusal.kind { return refused }
    return refusal.isWantOfData && refusal.kind != .ineffectiveSelection
      && example.unpublished != nil
  }

  /// What is wrong with an example's value, or nil where it is as declared.
  private func problem(
    with value: Double,
    printed: Double,
    of example: Manifest.Check.WorkedExample,
    refused: Bool
  ) -> String? {
    if refused {
      return
        "\(value.formatted) at the inputs of \(example.source), which a limit must refuse here"
    }
    if example.unpublished != nil {
      return
        "\(value.formatted) at the inputs of \(example.source), which are declared unpublished"
    }
    let missed = Self.isBeyond(value, printed, tolerance: example.tolerance)
    guard missed == (example.unreproduced == nil) else { return nil }
    let comparison =
      "\(value) where \(example.source) prints \(printed.formatted) (tolerance \(example.tolerance.formatted))"
    return missed ? comparison : "\(comparison), though the example is declared unreproduced"
  }

  private func ordering(
    _ check: Manifest.Check.Ordering,
    table: PackageTable,
    configuration: String
  ) throws(Refusal) -> [String] {
    if let over = check.over {
      return evaluatedOrdering(check, over: over, table: table, configuration: configuration)
    }
    let selection: ResolvedSelection
    let lower: PackageTable?
    let upper: PackageTable?
    do {
      selection =
        try package.resolve(
          table.conditions.mapValues(VariationChoice.one),
          configuration: configuration
        ).values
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
    selection: ResolvedSelection,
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
    selection: ResolvedSelection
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
          if !selections.contains(where: { selection.holds($0.1, on: $0.0) }) { return false }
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
    let names = over.keys.sorted()
    var compared = 0
    var violations = [String]()
    for point in Self.product(names.map { over[$0] ?? [] }) {
      let inputs = Dictionary(uniqueKeysWithValues: zip(names, point))
      guard
        let (lower, upper) = values(check, at: inputs, table: table, configuration: configuration)
      else { continue }
      compared += 1
      if lower > upper, Self.isBeyond(lower, upper, tolerance: 0) {
        violations.append("\(inputs.sorted { $0.key < $1.key }): \(lower) > \(upper)")
      }
    }
    var messages = [String]()
    if compared == 0 {
      messages.append(
        "\(check.lower) and \(check.upper) have no value together at any point of the grid"
      )
    }
    if !violations.isEmpty {
      let examples = violations.prefix(Self.examplesShown).joined(separator: "; ")
      messages.append(
        "\(check.lower) exceeds \(check.upper) at \(violations.count) of \(compared) points, e.g. \(examples)"
      )
    }
    return messages
  }

  /// The two identities an ordering compares at the inputs, or nil where either has no value.
  private func values(
    _ check: Manifest.Check.Ordering,
    at inputs: [String: Double],
    table: PackageTable,
    configuration: String
  ) -> (lower: Double, upper: Double)? {
    let choices = table.conditions.merging(check.conditions ?? [:]) { $1 }
      .mapValues(VariationChoice.one)
    let airframe = Airframe(
      model: check.model,
      serial: check.serial,
      modelYear: check.modelYear,
      embodied: check.embodied.map { Set($0.map(ModificationID.init(rawValue:))) }
    )
    func value(_ identity: String) -> Double? {
      try? package.evaluate(
        identity,
        inputs: inputs,
        choices: choices,
        configuration: configuration,
        airframe: airframe
      )
    }
    guard let lower = value(check.lower), let upper = value(check.upper) else { return nil }
    return (lower, upper)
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
    func mayRefuse(in table: PackageTable) -> Bool {
      sides.contains { table.conservative[$0.key]?.worsens(toward: $0.value) != false }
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

    /// How many refused because the table's own `where` excludes the point and no other table gives
    /// the identity there.
    var unpublished = 0

    /// The numeric inputs, as `table: input`, that print one value, so that no read lies a step
    /// beyond them.
    var notSwept = [String]()

    /// Counts a read that gave a value, a failure where it is infinite and the table prints no limit.
    mutating func count(_ reading: Reading, of table: PackageTable, at place: String) {
      guard reading.value.isFinite || (reading.value.isInfinite && !table.unbounded.isEmpty) else {
        failures.append("\(place): \(reading.value)")
        return
      }
      values += 1
      if reading.equations.values.contains(where: { !$0.clamped.isEmpty }) { clamped += 1 }
    }

    /// Counts a read that was refused where it may be.
    mutating func count(_ refusal: Refusal) {
      if refusal.kind.isOutsideEnvelope { guarded += 1 } else { unpublished += 1 }
    }
  }
}

extension PackageTable {
  /// A point with each input beyond a bound the table gives its equation moved to the bound.
  fileprivate func withinBounds(_ point: [Double]) -> [Double] {
    zip(inputs, point).map { name, x in
      guard let bounds = extrapolation[name] else { return x }
      return min(max(x, bounds.low ?? -.infinity), bounds.high ?? .infinity)
    }
  }
}
