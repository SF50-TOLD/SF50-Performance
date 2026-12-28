/// What a value was computed from. It only watches a calculation: nothing computed depends on it.
struct Trace: Hashable, Sendable {
  /// The keys of the tables read.
  var tables = Set<String>()

  /// The steps the value passed through, in the order they were made.
  var contributions = [Contribution]()

  /// The inputs a table was read at its edge for.
  var held = [HeldInput]()

  /// The axes read, each with the values on it that what was read is for.
  var axesRead = ResolvedSelection()

  /// The identities whose limits were checked for the calculation's own selection.
  var identitiesBounded = Set<String>()

  /// The variables read, those only a refusal's tests read aside.
  var variablesRead = Set<String>()

  /// The variables the tests of refusals read.
  var variablesTested = Set<String>()

  /// The axes left unset that a correction left out of the value names.
  var axesUnset = Set<String>()

  /// What it read, without the steps the values read passed through.
  var withoutContributions: Self {
    var copy = self
    copy.contributions = []
    return copy
  }

  /// Every variable read, by a computation or by the tests of a refusal.
  var variables: Set<String> { variablesRead.union(variablesTested) }

  /// What the tests of refusals read.
  var ofTests: Self {
    var copy = self
    copy.variablesTested.formUnion(copy.variablesRead)
    copy.variablesRead = []
    return copy
  }

  /// Adds what another value was computed from.
  mutating func merge(_ other: Self) {
    tables.formUnion(other.tables)
    for contribution in other.contributions { add(contribution) }
    for input in other.held where !held.contains(input) { held.append(input) }
    axesRead.merge(other.axesRead) { $0.union($1) }
    identitiesBounded.formUnion(other.identitiesBounded)
    variablesRead.formUnion(other.variablesRead)
    variablesTested.formUnion(other.variablesTested)
    axesUnset.formUnion(other.axesUnset)
  }

  /// Adds the axes conditions name, with their values.
  mutating func read(_ conditions: VariationValues) {
    for (axis, value) in conditions { axesRead[axis, default: []].insert(value) }
  }

  /// Adds the axes tests that passed name, each with the values a selection has of those they name.
  mutating func read(_ tests: [Test], under selection: ResolvedSelection) {
    for case let .selected(axis, value) in tests.flatMap(\.terms) {
      let isHeld = selection.holds(value, on: axis)
      axesRead[axis, default: []].formUnion(isHeld ? [value] : [])
    }
  }

  mutating func add(_ contribution: Contribution) {
    if !contributions.contains(contribution) { contributions.append(contribution) }
  }
}

extension Test {
  /// The tests this one is any of, or itself.
  fileprivate var terms: [Self] {
    if case .anyOf(let terms) = self { return terms.flatMap(\.terms) }
    return [self]
  }

  /// The axes whose selected values the test reads.
  var selectedAxes: [String] {
    switch self {
      case .predicate: []
      case .anyOf(let terms): terms.flatMap(\.selectedAxes)
      case .selected(let axis, _): [axis]
    }
  }
}

extension Evaluation {
  /// What the reads made so far were computed from.
  var trace: Trace { frames.value[0] }

  /// Changes the trace of the read in progress.
  func record(_ change: (inout Trace) -> Void) {
    change(&frames.value[frames.value.count - 1])
  }

  /// What `compute` gives and what it was computed from, which is left to the caller to record. A
  /// refusal drops it.
  func traced<Value>(_ compute: () throws(Refusal) -> Value) throws(Refusal) -> (Value, Trace) {
    frames.value.append(Trace())
    defer { frames.value.removeLast() }
    let value = try compute()
    return (value, frames.value[frames.value.count - 1])
  }

  func record(read table: PackageTable) {
    record { trace in
      trace.tables.insert(table.key)
      trace.read(table.conditions)
      trace.read(table.where, under: selection)
      for axis in table.categorical.keys {
        trace.axesRead[axis, default: []].formUnion(selection[axis] ?? [])
      }
    }
  }

  /// Records each input of a lookup at `point` that the table holds at an edge.
  func record(held point: [Double], of table: PackageTable, uncorrected: [String: Double])
    throws(Refusal)
  {
    guard !table.hold.isEmpty else { return }
    let reached = try table.heldPoint(point)
    for (index, name) in table.inputs.enumerated() where reached[index] != point[index] {
      let input = HeldInput(
        table: table.key,
        identity: Identity(rawValue: table.identity),
        variable: Variable(rawValue: name),
        value: point[index],
        heldAt: reached[index],
        side: point[index] < reached[index] ? .below : .above,
        given: uncorrected[name]
      )
      record { trace in
        if !trace.held.contains(input) { trace.held.append(input) }
      }
    }
  }

  func record(applied modifier: Modifier) {
    record { trace in
      trace.read(modifier.when)
      trace.read(modifier.where, under: selection)
    }
  }

  /// Records the step a modifier takes a value through.
  func record(_ modifier: Modifier, before: Double, after: Double) {
    let step = Contribution(
      source: .modifier(
        name: modifier.name,
        stage: modifier.stage,
        operation: modifier.operation.contributed,
        driver: modifier.driver.map { Variable(rawValue: $0.variable) }
      ),
      identity: Identity(rawValue: modifier.produces ?? modifier.targetIdentity),
      input: modifier.targetVariable.map(Variable.init(rawValue:)),
      label: modifier.label,
      before: before.limited,
      after: after.limited,
      conditions: Choices(modifier.when)
    )
    record { $0.add(step) }
  }

  /// Records a modifier left out only because axes it names are unset, whose selection could bring
  /// it in. One that lacks its own data in the configuration can't be brought in. Unless the
  /// modifier's tests were already read, only those on the selection are.
  func record(skipped modifier: Modifier, afterTests: Bool, pins: Pins) throws(Refusal) {
    let mismatched = modifier.when.filter { !selection.holds($0.value, on: $0.key) }
    var unset = Set(mismatched.keys.filter { selection[$0] == nil })
    guard afterTests || !mismatched.isEmpty, unset.count == mismatched.count,
      includes(modifier.withDocuments)
    else { return }
    for test in modifier.where where afterTests || test.variables.isEmpty {
      if try holds(test, pins: pins) { continue }
      let open = test.selectedAxes.filter { selection[$0] == nil }
      if open.isEmpty { return }
      unset.formUnion(open)
    }
    if canBring(modifier) { record { $0.axesUnset.formUnion(unset) } }
  }

  /// Whether the configuration has a document a modifier is for, and everything it reads.
  private func canBring(_ modifier: Modifier) -> Bool {
    let documents = package.configurationDocuments[configuration] ?? []
    guard modifier.documents.isEmpty || !documents.isDisjoint(with: modifier.documents) else {
      return false
    }
    let read = Dataflow.Declaration(modifier).reads.map(\.name)
    return package.identities(in: configuration)
      .isSuperset(of: read.filter(package.identityNames.contains))
  }

  func record(applied combination: Combination, before: Double, after: Double) {
    let step = Contribution(
      source: .combination(name: combination.name, rule: combination.rule.rawValue),
      identity: Identity(rawValue: combination.produces),
      input: nil,
      label: combination.label,
      before: before.limited,
      after: after.limited,
      conditions: [:]
    )
    record { trace in
      trace.read(combination.when)
      trace.read(combination.where, under: selection)
      trace.add(step)
    }
  }

  func record(applied band: Interpolation, before: Double, after: Double) {
    let step = Contribution(
      source: .interpolation(name: band.name, variable: Variable(rawValue: band.variable)),
      identity: Identity(rawValue: band.identity),
      input: nil,
      label: band.label(in: package.unit(of: Variable(rawValue: band.variable))),
      before: before.limited,
      after: after.limited,
      conditions: [:]
    )
    record { trace in
      trace.read(band.when)
      trace.add(step)
    }
  }

  /// Records what a solved value was read from: what the trial at it read, but neither the steps of
  /// its values nor the inputs the solution sets itself.
  func record(solved solution: Solution, value: Double, trial: Trace) {
    var reads = trial.withoutContributions
    let set = Set(solution.binds.keys).union([solution.variable])
    reads.variablesRead.subtract(set)
    reads.variablesTested.subtract(set)
    let step = Contribution(
      source: .solution(name: solution.name),
      identity: Identity(rawValue: solution.produces),
      input: nil,
      label: solution.name,
      before: value.limited,
      after: value.limited,
      conditions: [:]
    )
    record { trace in
      trace.merge(reads)
      trace.read(solution.when)
      trace.add(step)
    }
  }

  /// Records a limit whose number caps a solution.
  func record(capping limit: PackageLimit) {
    record { trace in
      trace.read(limit.conditions)
      trace.read(limit.where, under: selection)
    }
  }
}

extension Modifier.Operation {
  fileprivate var contributed: Contribution.Operation {
    switch self {
      case .fraction: .fraction
      case .add: .add
      case .replace: .replace
      case .scale: .scale
    }
  }
}
