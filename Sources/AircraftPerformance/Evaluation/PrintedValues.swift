import Synchronization

extension PerformancePackage {
  /// The numbers the package states for an input: those its tables are printed at, and those its
  /// limits, tests, corrections and interpolations compare it with. Those of an input derived as
  /// equal to it are among them.
  ///
  /// They are collected for every input the first time any is asked for.
  func printedValues(of name: String) -> [Double] {
    printedNumbers.withLock { collected in
      if let collected { return collected[name] ?? [] }
      let found = collectedPrintedValues()
      collected = found
      return found[name] ?? []
    }
  }

  private func collectedPrintedValues() -> [String: [Double]] {
    var found = PrintedValues()
    for table in tables { found.add(table) }
    for modifier in modifiers { found.add(modifier) }
    for limit in limits.values.joined() { found.add(limit) }
    for interpolation in interpolations {
      found.add([interpolation.between.0, interpolation.between.1], to: interpolation.variable)
    }
    let tests =
      combinations.flatMap(\.where) + refusals.values.joined().flatMap(\.where)
    for test in tests { found.add(test) }
    let inputs = variables.filter { $0.value.role == .input }.keys
    return Dictionary(
      uniqueKeysWithValues: inputs.map {
        ($0, equalInputs(to: $0).flatMap { found.values(of: $0) })
      }
    )
  }

  /// An input and those the package derives as equal to it, however deeply.
  fileprivate func equalInputs(to name: String) -> [String] {
    var names = [name]
    var index = 0
    while index < names.count {
      let source = names[index]
      names +=
        variables.filter { derived, declaration in
          declaration.derivation?.rule == .equal && declaration.derivation?.sources == [source]
            && !names.contains(derived)
        }.keys
      index += 1
    }
    return names
  }
}

extension Aircraft {
  /// The numbers printed for each of some inputs in the tables that some identities may be read
  /// from under the values chosen; none for one that no such table takes.
  func printedValues(of variables: [Variable], for identities: Set<Identity>, choices: Choices)
    -> [Variable: [Double]]
  {
    let dataflow = dataflow()
    let chosen = equipment.merging(choices).evaluatorChoices
    var columns = PrintedValues()
    for identity in identities {
      for table in dataflow.tables(of: identity.rawValue, chosen) { columns.add(columnsOf: table) }
    }
    return Dictionary(
      uniqueKeysWithValues: variables.map { variable in
        (variable, package.equalInputs(to: variable.rawValue).flatMap(columns.values(of:)))
      }
    )
  }
}

/// The numbers a package states, by the variable they are of.
private struct PrintedValues {
  private var numbers = [String: Set<Double>]()

  /// The variables a limit bounds by an identity's value.
  private var boundVariables = [String: Set<String>]()

  /// Each identity's printed values.
  private var results = [String: Set<Double>]()

  /// The numbers of a variable, with every value printed for an identity that limits it.
  func values(of name: String) -> [Double] {
    let limiting = boundVariables.filter { $0.value.contains(name) }.keys
    return limiting.reduce(into: numbers[name] ?? []) { $0.formUnion(results[$1] ?? []) }.sorted()
  }

  mutating func add(_ table: PackageTable) {
    add(columnsOf: table)
    for test in table.where { add(test) }
  }

  mutating func add(columnsOf table: PackageTable) {
    let columns = table.printedColumns()
    for (name, column) in zip(table.inputs, columns) where table.categorical[name] == nil {
      numbers[name, default: []].formUnion(column)
    }
    if let column = columns.last { results[table.identity, default: []].formUnion(column) }
  }

  mutating func add(_ modifier: Modifier) {
    for test in modifier.where { add(test) }
    guard let driver = modifier.driver else { return }
    add([driver.pivot] + [driver.limits.0, driver.limits.1].compactMap(\.self), to: driver.variable)
  }

  mutating func add(_ limit: PackageLimit) {
    for test in limit.where { add(test) }
    guard let variable = limit.bounds else { return }
    switch limit.value {
      case .number(let number): add([number], to: variable)
      case .identity(let identity): boundVariables[identity, default: []].insert(variable)
      case .values: break
    }
  }

  mutating func add(_ test: Test) {
    switch test {
      case .anyOf(let terms): for term in terms { add(term) }
      case let .predicate(variable, _, value): add([value], to: variable)
      case .selected: break
    }
  }

  mutating func add(_ values: [Double], to variable: String) {
    numbers[variable, default: []].formUnion(values)
  }
}
