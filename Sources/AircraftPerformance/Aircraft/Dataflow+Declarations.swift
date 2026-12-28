extension Dataflow {
  /// What a table, combination, solution, modifier, interpolation or limit names and reads.
  struct Declaration: Sendable {
    var conditions: VariationValues = [:]

    /// The values of the axes a table takes as inputs.
    var categorical: [String: [String]] = [:]

    var tests: [Test] = []

    /// The documents it reads from, empty for any, and the identities that must be read from them.
    var documents: Set<String> = []
    var documented: [String] = []

    /// The values its reads are made under.
    var under: VariationValues = [:]

    var reads: [Read]

    /// One name a declaration reads, an identity or a variable.
    struct Read: Sendable {
      let name: String

      /// The variables the declaration sets for what computes this.
      var supplies: Set<String> = []

      /// Whether modifiers apply to what computes this.
      var isCorrected = true

      /// Whether giving it only adds a check.
      var isOptional = false

      /// The one input value a correction reading it is published for.
      var onlyValue: Double?
    }
  }

  /// Whether a declaration's conditions, tests and documents must hold under a selection, or only
  /// may, an unset axis taking any value the configuration has on it. A numeric test may hold unless
  /// the inputs given say it doesn't.
  enum Match {
    case matching, consistent
  }
}

extension Dataflow.Declaration {
  init(_ table: PackageTable) {
    let variables = table.inputs.filter { table.categorical[$0] == nil }
    self.init(
      conditions: table.conditions,
      categorical: table.categorical,
      tests: table.where,
      reads: (variables + table.where.flatMap(\.variables)).map { Read(name: $0) }
    )
  }

  init(_ combination: Combination, identities: Set<String>) {
    let names = combination.of + combination.rule.inputs + combination.where.flatMap(\.variables)
    self.init(
      conditions: combination.when,
      tests: combination.where,
      documents: Set(combination.documents),
      documented: combination.of.filter(identities.contains),
      under: combination.under,
      reads: names.map { Read(name: $0) }
    )
  }

  init(_ solution: Solution) {
    let supplies = Set(solution.binds.keys).union([solution.variable])
    var reads = ([solution.identity] + solution.binds.values).map {
      Read(name: $0, supplies: supplies, isCorrected: solution.modifiers)
    }
    if case .identity(let target) = solution.target { reads.append(Read(name: target)) }
    self.init(conditions: solution.when, reads: reads)
  }

  init(_ limit: PackageLimit, under: VariationValues) {
    var names = limit.where.flatMap(\.variables)
    if let bounds = limit.bounds, !limit.boundsAxis { names.append(bounds) }
    if case .identity(let identity) = limit.value { names.append(identity) }
    self.init(under: under, reads: names.map { Read(name: $0, isOptional: limit.ifGiven) })
  }

  init(_ interpolation: Interpolation) {
    let variable = interpolation.variable
    self.init(
      conditions: interpolation.when,
      tests: [
        .predicate(variable: variable, comparison: .greater, value: interpolation.between.0),
        .predicate(variable: variable, comparison: .less, value: interpolation.between.1)
      ],
      reads: [Read(name: variable)]
    )
  }

  init(_ modifier: Modifier) {
    var reads = modifier.valueTable.map { [Read(name: $0)] } ?? []
    if let basis = modifier.basis {
      reads.append(Read(name: basis.table, supplies: Set(basis.pinned.keys)))
    }
    var tested = modifier.where.flatMap(\.variables)
    if let driver = modifier.driver, driver.per != nil || driver.isLimited {
      let only = driver.limits.0 == driver.limits.1 ? driver.limits.0 : nil
      reads.append(Read(name: driver.variable, onlyValue: only))
      tested.removeAll { $0 == driver.variable }
    }
    self.init(
      conditions: modifier.when,
      tests: modifier.where,
      documents: Set(modifier.documents),
      documented: [modifier.targetIdentity],
      reads: reads + tested.map { Read(name: $0) }
    )
  }
}

extension Modifier {
  /// The identity whose calculation it takes part in: the one it produces, else the one it targets.
  var correctedIdentity: String {
    correctsInput ? targetIdentity : produces ?? target
  }
}

// MARK: - Predicates

extension Dataflow {
  func meets(
    _ value: String,
    on axis: String,
    _ selection: ResolvedSelection,
    _ match: Match
  ) -> Bool {
    if let selected = selection[axis] { return selected.contains(value) }
    return match == .consistent && offers(value, on: axis)
  }

  private func meets(
    _ test: Test,
    _ selection: ResolvedSelection,
    _ match: Match,
    _ inputs: GivenInputs?
  ) -> Bool {
    switch test {
      case let .predicate(variable, comparison, value):
        inputs?.outcomes(of: variable, comparison, value).contains(true) ?? true
      case let .selected(axis, value): meets(value, on: axis, selection, match)
      case .anyOf(let terms): terms.contains { meets($0, selection, match, inputs) }
    }
  }

  /// Whether every one of a declaration's tests may hold.
  func mayPass(
    _ tests: [Test],
    _ selection: ResolvedSelection,
    at inputs: GivenInputs
  ) -> Bool {
    tests.allSatisfy { meets($0, selection, .consistent, inputs) }
  }

  /// Whether the selection has every value a declaration's conditions name.
  func isChosen(_ declaration: Declaration, _ selection: ResolvedSelection) -> Bool {
    matches(declaration.conditions, selection)
  }

  func admits(
    _ declaration: Declaration,
    _ selection: ResolvedSelection,
    _ match: Match,
    at inputs: GivenInputs? = nil
  ) -> Bool {
    declaration.conditions.allSatisfy { meets($0.value, on: $0.key, selection, match) }
      && declaration.categorical.allSatisfy { axis, values in
        values.contains { meets($0, on: axis, selection, match) }
      }
      && declaration.tests.allSatisfy { meets($0, selection, match, inputs) }
      && isReadable(declaration, selection)
  }

  /// Whether a declaration reads an identity the configuration gives under no selection.
  func isLackingData(_ declaration: Declaration) -> Bool {
    declaration.reads.contains {
      package.identityNames.contains($0.name) && !identities.contains($0.name)
    }
  }

  /// Whether a declaration applies under a selection whatever the inputs.
  func isCertain(_ declaration: Declaration, _ selection: ResolvedSelection) -> Bool {
    admits(declaration, selection, .matching)
      && declaration.tests.allSatisfy(\.variables.isEmpty)
      && (declaration.documents.isEmpty
        || declaration.documented.allSatisfy {
          documents(of: $0, selection).isSubset(of: declaration.documents)
        })
  }

  /// Whether each identity a declaration needs from its documents can be read from one of them.
  private func isReadable(_ declaration: Declaration, _ selection: ResolvedSelection) -> Bool {
    guard !declaration.documents.isEmpty else { return true }
    let under = selection.merging(declaration.under.mapValues { [$0] }) { $1 }
    let found = declaration.documented.map { documents(of: $0, under) }.filter { !$0.isEmpty }
    return !found.isEmpty && found.allSatisfy { !$0.isDisjoint(with: declaration.documents) }
  }

  /// The documents of the tables an identity may be read from.
  private func documents(
    of identity: String,
    _ selection: ResolvedSelection,
    seen: Set<String> = []
  ) -> Set<String> {
    let own = (tables[identity] ?? []).filter { table in
      table.conditions.allSatisfy { meets($0.value, on: $0.key, selection, .consistent) }
    }
    if !own.isEmpty || seen.contains(identity) { return Set(own.map(\.document)) }
    let targets = package.modifiers.filter { $0.produces == identity && $0.isFor(reader) }
      .map(\.targetIdentity)
    return targets.reduce(into: []) {
      $0.formUnion(documents(of: $1, selection, seen: seen.union([identity])))
    }
  }

  /// The axes a declaration names, those of a group of tests another term settles aside.
  func namedAxes(
    of declaration: Declaration,
    _ selection: ResolvedSelection,
    at inputs: GivenInputs? = nil
  ) -> Set<String> {
    declaration.tests.reduce(
      into: Set(declaration.conditions.keys).union(declaration.categorical.keys)
    ) { $0.formUnion(namedAxes(of: $1, selection, inputs)) }
  }

  private func namedAxes(
    of test: Test,
    _ selection: ResolvedSelection,
    _ inputs: GivenInputs?
  ) -> Set<String> {
    switch test {
      case .predicate: []
      case .selected(let axis, _): [axis]
      case .anyOf(let terms):
        terms.contains { isSettling($0, selection, inputs) }
          ? [] : terms.reduce(into: []) { $0.formUnion(namedAxes(of: $1, selection, inputs)) }
    }
  }

  private func isSettling(
    _ term: Test,
    _ selection: ResolvedSelection,
    _ inputs: GivenInputs?
  ) -> Bool {
    switch term {
      case .anyOf: false
      case let .selected(axis, value): selection.holds(value, on: axis)
      case let .predicate(variable, comparison, value):
        inputs?.outcomes(of: variable, comparison, value) == [true]
    }
  }
}
