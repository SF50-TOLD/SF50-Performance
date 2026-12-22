/// One calculation: a configuration, a resolved selection and the user's inputs.
///
/// This is a port of Data-Extraction's reference evaluator (`evaluate.py`). Copies made for an
/// interpolation's ends, a combination's `under` values or a solution share or reset the caches as the
/// reference evaluator does.
struct Evaluation {
  /// How many times a solution halves the range of its input.
  private static let solvingSteps = 50

  let package: PerformancePackage
  let configuration: String
  var selection: VariationValues
  var inputs: [String: Double]
  var mode: ReadMode
  var modifiers: Bool
  let embodied: Set<String>?
  let given: [String: Double]
  var choices: VariationValues
  var results = Box<[ResultKey: Double]>([:])
  var active = Box<Set<ActiveKey>>([])
  var enforced = Box<Set<EnforcedKey>>([])
  var unbounded = Set<String>()
  var reader = TableReader.lookup
  var readings = Box(EquationReadings())
  var limitPolicy = LimitPolicy.refuse
  /// The limits this calculation was found beyond under ``LimitPolicy/warn``, each with the refusal
  /// ``LimitPolicy/refuse`` gives for it.
  var exceeded = Box<[(limit: LimitExceedance, refusal: Refusal)]>([])

  /// This calculation with every table interpolated, as modifiers' value tables are read.
  var interpolating: Self {
    guard mode != .interpolate else { return self }
    var copy = self
    copy.mode = .interpolate
    return copy
  }

  init(
    package: PerformancePackage,
    configuration: String,
    selection: VariationValues,
    inputs: [String: Double],
    mode: ReadMode,
    modifiers: Bool,
    embodied: Set<String>?,
    given: [String: Double],
    choices: VariationValues,
    reader: TableReader = .lookup,
    limitPolicy: LimitPolicy = .refuse
  ) {
    self.package = package
    self.configuration = configuration
    self.selection = selection
    self.inputs = inputs
    self.mode = mode
    self.modifiers = modifiers
    self.embodied = embodied
    self.given = given
    self.choices = choices
    self.reader = reader
    self.limitPolicy = limitPolicy
  }

  private static func refuseTakingAll(_ modifiers: [Modifier], shares: [Double]) throws(Refusal) {
    let taking = zip(modifiers, shares).filter {
      $0.0.operation == .fraction && $0.0.basis == nil && $0.1 < 0
    }
    let taken = -compensatedSum(taking.map(\.1))
    guard taken >= 1 else { return }
    throw Refusal(
      .outsideEnvelope(.within),
      "\(taking.map(\.0.name).joined(separator: ", ")): a decrease of \((taken * 100).rounded(.toNearestOrEven).formatted)% would take away all of the figure corrected"
    )
  }

  private static func refuseTakingWholeDistance(
    _ modifiers: [Modifier],
    shares: [Double],
    start: Double
  ) throws(Refusal) {
    let taking = zip(modifiers, shares).compactMap { modifier, share -> (String, Double)? in
      guard share < 0,
        modifier.operation == .add || (modifier.operation == .fraction && modifier.basis == nil)
      else { return nil }
      return (modifier.name, modifier.operation == .add ? share : share * start)
    }
    let taken = -compensatedSum(taking.map(\.1))
    guard !taking.isEmpty, taken >= start else { return }
    throw Refusal(
      .outsideEnvelope(.within),
      "\(taking.map(\.0).joined(separator: ", ")): a decrease of \(taken.formatted) would take away all of the \(start.formatted) distance corrected"
    )
  }

  /// Refuses a stage that would decrease a limit table's no limit (positive infinity): the limit lies
  /// beyond the printed values by an amount the manual doesn't give, so how far a decrease brings it
  /// down isn't known.
  private static func refuseDecreasingNoLimit(_ names: [String], start: Double) throws(Refusal) {
    guard start == .infinity else { return }
    throw Refusal(
      .outsideEnvelope(.within),
      "\(names.joined(separator: ", ")): the value corrected imposes no limit, beyond the printed values by an amount the manual doesn't give, so a decrease from it has no value"
    )
  }

  /// This calculation at other inputs, with fresh caches.
  func restarted(inputs: [String: Double]) -> Self {
    var copy = self
    copy.inputs = inputs
    copy.resetCaches()
    return copy
  }

  private mutating func resetCaches() {
    results = Box([:])
    active = Box([])
    enforced = Box([])
  }

  // MARK: Identities

  /// An identity's running value after its modifiers' stages up to `until` (all when nil).
  func value(_ identity: String, pins: Pins = [:], until: Int? = nil) throws(Refusal) -> Double {
    if let given = given[identity] { return given }
    let key = ResultKey(identity: identity, pins: pins, until: until, mode: mode, reader: reader)
    if let result = results.value[key] { return result }
    let running = ActiveKey(result: key, selection: selection)
    guard !active.value.contains(running) else {
      throw Refusal(.invalid, "\(identity) depends on itself")
    }
    active.value.insert(running)
    defer { active.value.remove(running) }
    if pins.isEmpty { try enforce(identity) }
    let result: Double
    if let band = try band(identity, pins: pins) {
      result = try interpolated(band, pins: pins) { end, pinned throws(Refusal) in
        try end.value(identity, pins: pinned, until: until)
      }
    } else if let combination = try selfCombination(identity, pins: pins) {
      result = try combine(combination, pins: pins) { other throws(Refusal) in
        try other.value(identity, pins: pins, until: until)
      }
    } else {
      result = try run(
        outputModifiers(identity),
        start: try printed(identity, pins: pins),
        pins: pins,
        until: until
      )
    }
    results.value[key] = result
    return result
  }

  /// A cumulative identity's running value between `origin`'s inputs and this calculation's.
  func segment(
    _ identity: String,
    origin: Self,
    pins: Pins = [:],
    until: Int? = nil
  ) throws(Refusal) -> Double {
    let tables = [try table(identity, pins: pins), try origin.table(identity, pins: pins)]
    if tables.contains(where: { $0 == nil }),
      package.tables.contains(where: { $0.identity == identity && $0.datum != nil })
    {
      throw missing(identity)
    }
    guard let end = tables[0], let start = tables[1], end.datum != nil, start.datum != nil else {
      throw Refusal(
        .invalid,
        "\(identity) has no cumulative table here, so it has no value between two points"
      )
    }
    if pins.isEmpty {
      try enforce(identity)
      try origin.enforce(identity)
    }
    let difference = try lookup(end, pins: pins) - origin.lookup(start, pins: pins)
    return try run(
      outputModifiers(identity),
      start: difference,
      pins: pins,
      until: until,
      origin: origin
    )
  }

  /// An identity's value before its own modifiers.
  func printed(_ identity: String, pins: Pins) throws(Refusal) -> Double {
    if let given = given[identity] { return given }
    if let band = try band(identity, pins: pins) {
      return try interpolated(band, pins: pins) { end, pinned throws(Refusal) in
        try end.printed(identity, pins: pinned)
      }
    }
    if let table = try table(identity, pins: pins) { return try lookup(table, pins: pins) }
    if package.combinations.contains(where: { $0.produces == identity }) {
      guard let combination = try applicableCombination(identity, pins: pins) else {
        throw missing(identity)
      }
      return try combine(combination, pins: pins) { other throws(Refusal) in
        try other.printed(identity, pins: pins)
      }
    }
    let solutions = package.solutions.filter { $0.produces == identity }
    if !solutions.isEmpty {
      let applicable = solutions.filter { matches($0.when, selection) }
      guard !applicable.isEmpty else { throw missing(identity) }
      return try solved(
        try single(applicable.map(\.name), identity: identity, in: applicable),
        pins: pins
      )
    }
    let producers = package.modifiers.filter { $0.produces == identity }
    if !producers.isEmpty { return try producedFrom(producers, identity: identity, pins: pins) }
    throw missing(identity)
  }

  private func solved(_ solution: Solution, pins: Pins) throws(Refusal) -> Double {
    let target: Double
    switch solution.target {
      case .number(let number): target = number
      case .identity(let identity): target = try value(identity, pins: pins)
    }
    var printed = interpolating
    printed.modifiers = false
    printed.resetCaches()
    printed.exceeded = Box([])

    func reading(_ value: Double) throws(Refusal) -> Double? {
      do {
        return try printed.value(
          solution.identity,
          pins: pins.merging([solution.variable: value]) { $1 }
        )
      } catch  where error.isWantOfData {
        return nil
      }
    }

    let owner = "\(solution.produces) (\(solution.name))"
    var (low, high) = solution.between
    var atLow = try reading(low)
    var atHigh = try reading(high)
    guard let lowValue = atLow, lowValue <= target else {
      let reads =
        atLow.map { "reads \($0.formatted), above \(target.formatted)," } ?? "has no value"
      throw Refusal(
        .outsideEnvelope(.below),
        "\(owner): \(solution.identity) \(reads) at \(solution.variable) \(low.formatted)"
      )
    }
    if let highValue = atHigh, highValue < target {
      throw Refusal(
        .outsideEnvelope(.above),
        "\(owner): \(solution.identity) reads \(highValue.formatted) at \(solution.variable) \(high.formatted), short of \(target.formatted)"
      )
    }
    for _ in 0..<Self.solvingSteps {
      let middle = (low + high) / 2
      let value = try reading(middle)
      if let value, value <= target {
        low = middle
        atLow = value
      } else {
        high = middle
        atHigh = value
      }
    }
    guard let highValue = atHigh, let lowValue = atLow else {
      throw Refusal(
        .outsideEnvelope(.above),
        "\(owner): \(solution.identity) has no value beyond \(solution.variable) \(low.formatted), short of \(target.formatted)"
      )
    }
    if highValue == lowValue { return low }
    return low + (high - low) * (target - lowValue) / (highValue - lowValue)
  }

  /// The combination that gives an identity from its own value under other variation values, where no
  /// table of it applies; the identity's modifiers apply to the value it reads rather than to its result.
  private func selfCombination(_ identity: String, pins: Pins) throws(Refusal) -> Combination? {
    guard try table(identity, pins: pins) == nil,
      let combination = try applicableCombination(identity, pins: pins),
      combination.readsOwnProduct
    else { return nil }
    return combination
  }

  /// The one combination producing an identity that applies here, if any.
  private func applicableCombination(_ identity: String, pins: Pins) throws(Refusal)
    -> Combination?
  {
    var applicable = [Combination]()
    for combination in package.combinations where combination.produces == identity {
      if try combinationApplies(combination, pins: pins) { applicable.append(combination) }
    }
    guard !applicable.isEmpty else { return nil }
    return try single(applicable.map(\.name), identity: identity, in: applicable)
  }

  private func combinationApplies(_ combination: Combination, pins: Pins) throws(Refusal) -> Bool {
    guard matches(combination.when, selection) else { return false }
    guard try passes(combination.where, pins: pins) else { return false }
    return try fromCombinedDocuments(combination, pins: pins)
  }

  private func fromCombinedDocuments(
    _ combination: Combination,
    pins: Pins
  ) throws(Refusal) -> Bool {
    guard !combination.documents.isEmpty else { return true }
    let evaluation = try under(combination.under)
    let combined = Set(package.combinations.map(\.produces))
    var read = Set<String>()
    var readFromNoTable = false
    for identity in combination.of {
      let documents = try evaluation.documents(identity, pins: pins)
      read.formUnion(documents)
      if documents.isEmpty, !combined.contains(identity) { readFromNoTable = true }
    }
    return !readFromNoTable && read.isSubset(of: combination.documents)
  }

  /// The documents of the tables an identity is read from under this selection.
  private func documents(_ identity: String, pins: Pins) throws(Refusal) -> Set<String> {
    Set(try sources(identity, pins: pins).map(\.document))
  }

  /// The tables an identity is read from under this selection: within a band, those its ends read;
  /// else its own table; else, for an identity modifiers produce, their target's; none for an identity
  /// only a combination or a solution gives.
  private func sources(_ identity: String, pins: Pins) throws(Refusal) -> [PackageTable] {
    if let band = try band(identity, pins: pins) {
      var tables = [PackageTable]()
      for (end, pinned) in try ends(band, pins: pins) {
        tables += try end.sources(identity, pins: pinned)
      }
      return tables
    }
    if let table = try table(identity, pins: pins) { return [table] }
    let targets = package.modifiers.filter { $0.produces == identity }.map(\.target)
    guard !targets.isEmpty else { return [] }
    return try sources(try single(targets, identity: identity, in: targets), pins: pins)
  }

  private func band(_ identity: String, pins: Pins) throws(Refusal) -> Interpolation? {
    let documents = package.configurationDocuments[configuration] ?? []
    let declared = package.interpolations.filter {
      $0.identity == identity && matches($0.when, selection) && $0.applies(with: documents)
    }
    var spanning = [Interpolation]()
    for entry in declared where entry.spans(try variable(entry.variable, pins: pins)) {
      spanning.append(entry)
    }
    guard spanning.count <= 1 else {
      throw Refusal(
        .ambiguousSelection,
        "\(identity): \(spanning.map(\.name)) all apply under \(selection.sorted { $0.key < $1.key })"
      )
    }
    return spanning.first
  }

  private func interpolated(
    _ band: Interpolation,
    pins: Pins,
    read: (Self, Pins) throws(Refusal) -> Double
  ) throws(Refusal) -> Double {
    let value = try variable(band.variable, pins: pins)
    if package.yesOrNo.contains(band.identity) {
      var lesser = Double.infinity
      for (end, pinned) in try ends(band, pins: pins) {
        lesser = min(lesser, try read(end, pinned))
      }
      return lesser
    }
    if mode == .grid {
      let point = try PackageTable.conservative(
        band.variable,
        value,
        keys: [band.between.0, band.between.1]
      )
      let (evaluation, pinned) = try end(band, value: point, pins: pins)
      return try read(evaluation, pinned)
    }
    let ends = try ends(band, pins: pins)
    let below = try read(ends[0].0, ends[0].1)
    let above = try read(ends[1].0, ends[1].1)
    if below.isInfinite || above.isInfinite {
      if below == above { return below }
      throw Refusal(
        .outsideEnvelope(.within),
        "\(band.identity): \(band.variable) \(value.formatted) lies between a printed limit and none (\(band.name))"
      )
    }
    return band.interpolate(value, below: below, above: above)
  }

  /// This calculation at each of a band's printed values, lower first, as ``end(_:value:pins:)`` sets it.
  private func ends(_ band: Interpolation, pins: Pins) throws(Refusal) -> [(Self, Pins)] {
    let low = try end(band, value: band.between.0, pins: pins)
    let high = try end(band, value: band.between.1, pins: pins)
    return [low, high]
  }

  private func end(
    _ band: Interpolation,
    value: Double,
    pins: Pins
  ) throws(Refusal) -> (Self, Pins) {
    var (evaluation, pinned) = try at(band.variable, value: value, pins: pins)
    if band.endsBeyondLimits || limitPolicy == .warn { evaluation.unbounded.insert(band.variable) }
    return (evaluation, pinned)
  }

  private func at(_ name: String, value: Double, pins: Pins) throws(Refusal) -> (Self, Pins) {
    guard !package.identities.contains(name) else {
      throw Refusal(
        .invalid,
        "\(name) is produced, so it can't be set to a value its tables are printed at"
      )
    }
    let pinned = pins[name] != nil ? pins.merging([name: value]) { $1 } : pins
    return (restarted(inputs: inputs.merging([name: value]) { $1 }), pinned)
  }

  /// The table that gives an identity under this selection, whose tests hold.
  func table(_ identity: String, pins: Pins) throws(Refusal) -> PackageTable? {
    try package.select(configuration: configuration, identity: identity, selection: selection) {
      table throws(Refusal) in try passes(table.where, pins: pins)
    }
  }

  func lookup(_ table: PackageTable, pins: Pins) throws(Refusal) -> Double {
    var point = [Double]()
    point.reserveCapacity(table.inputs.count)
    for name in table.inputs { point.append(try tableInput(table, name: name, pins: pins)) }
    guard reader == .equation, let equation = table.equation else {
      if reader == .equation, !table.inputs.isEmpty { readings.value.uncovered.insert(table.key) }
      return try table.lookup(point, mode: mode)
    }
    return try equationValue(table, equation: equation, point: point)
  }

  private func tableInput(_ table: PackageTable, name: String, pins: Pins) throws(Refusal) -> Double
  {
    guard let values = table.categorical[name] else {
      return try correctedInput(table.identity, name: name, pins: pins)
    }
    guard let selected = selection[name], let index = values.firstIndex(of: selected) else {
      throw Refusal(
        .noData,
        "\(table.identity) (\(table.key)) takes \(name), which the selection doesn't set"
      )
    }
    return Double(index)
  }

  /// A combination's rule applied to its identities' values under its `under` values; `own` reads the
  /// identity it produces, where it combines that identity too.
  private func combine(
    _ combination: Combination,
    pins: Pins,
    own: (Self) throws(Refusal) -> Double
  ) throws(Refusal) -> Double {
    let evaluation = try under(combination.under)
    var values = [Double]()
    for identity in combination.of {
      values.append(
        identity == combination.produces
          ? try own(evaluation) : try evaluation.value(identity, pins: pins)
      )
    }
    let result = try combination.apply(values)
    guard !result.isNaN else {
      throw Refusal(
        .invalid,
        "\(combination.name): \(combination.rule.rawValue) of \(values) has no value"
      )
    }
    return result
  }

  /// This calculation with `values` chosen in place of the selection's and the selection resolved again.
  private func under(_ values: VariationValues) throws(Refusal) -> Self {
    if values.allSatisfy({ selection[$0.key] == $0.value }) { return self }
    let choices = self.choices.merging(values) { $1 }
    var copy = self
    copy.selection = try Selection.resolve(package.variations, choices: choices)
    copy.choices = choices
    copy.results = Box([:])
    copy.enforced = Box([])
    return copy
  }

  private func producedFrom(
    _ producers: [Modifier],
    identity: String,
    pins: Pins
  ) throws(Refusal) -> Double {
    guard modifiers else {
      throw Refusal(.invalid, "\(identity) is produced by modifiers, which are off")
    }
    let targets = producers.map(\.target)
    return try value(try single(targets, identity: identity, in: targets), pins: pins)
  }

  private func missing(_ identity: String) -> Refusal {
    if package.identities.contains(identity) {
      return Refusal(
        .noData,
        "No table gives \(identity) in \(configuration) under \(selection.sorted { $0.key < $1.key })"
      )
    }
    return Refusal(.invalid, "The package defines no \(identity)")
  }

  // MARK: Variables

  private func correctedInput(_ identity: String, name: String, pins: Pins) throws(Refusal)
    -> Double
  {
    try run(
      inputModifiers(identity, name: name),
      start: try variable(name, pins: pins),
      pins: pins,
      until: nil
    )
  }

  /// A variable's value: pinned, else produced by another identity, else the user's input, else derived.
  func variable(_ name: String, pins: Pins) throws(Refusal) -> Double {
    if isSupplied(name, pins: pins) { return try suppliedValue(name, pins: pins) }
    if let (first, second) = Vocabulary.derived[name], isSupplied(first, pins: pins),
      isSupplied(second, pins: pins)
    {
      return try derived(name, pins: pins)
    }
    throw Refusal(.invalid, "The calculation needs an input \(name.debugDescription)")
  }

  private func isSupplied(_ name: String, pins: Pins) -> Bool {
    pins[name] != nil || package.identities.contains(name) || inputs[name] != nil
  }

  private func suppliedValue(_ name: String, pins: Pins) throws(Refusal) -> Double {
    if let pinned = pins[name] { return pinned }
    if package.identities.contains(name) { return try value(name, pins: pins) }
    guard let input = inputs[name] else {
      throw Refusal(.invalid, "The calculation needs an input \(name.debugDescription)")
    }
    return input
  }

  private func derived(_ name: String, pins: Pins) throws(Refusal) -> Double {
    let temperature = try requiredUnit(["temperature", "isa-deviation"])
    let deviation = try requiredUnit(["isa-deviation", "temperature"])
    let altitude = try requiredUnit(["altitude"])
    guard let (source, _) = Vocabulary.derived[name] else {
      throw Refusal(.invalid, "\(name) can't be derived")
    }
    let known = try suppliedValue(source, pins: pins)
    let height = try suppliedValue("altitude", pins: pins)
    do {
      if name == "isa-deviation" {
        return try Atmosphere.isaDeviation(
          temperature: known,
          altitude: height,
          temperatureUnit: temperature,
          altitudeUnit: altitude,
          deviationUnit: deviation,
          definition: package.standardTemperature
        )
      }
      return try Atmosphere.temperature(
        deviation: known,
        altitude: height,
        deviationUnit: deviation,
        altitudeUnit: altitude,
        temperatureUnit: temperature,
        definition: package.standardTemperature
      )
    } catch {
      throw Refusal(.invalid, "\(name) can't be derived: \(error.message)")
    }
  }

  private func requiredUnit(_ names: [String]) throws(Refusal) -> String {
    for name in names {
      if let unit = try package.unit(name) { return unit }
    }
    throw Refusal(
      .invalid,
      "The package declares no unit for \(names[0]), so it can't be converted"
    )
  }

  // MARK: Tests

  /// Whether every test holds; every numeric test in an any-of group is evaluated.
  func passes(_ tests: [Test], pins: Pins) throws(Refusal) -> Bool {
    var all = true
    for test in tests where !(try holds(test, pins: pins)) { all = false }
    return all
  }

  private func holds(_ test: Test, pins: Pins) throws(Refusal) -> Bool {
    switch test {
      case .anyOf(let terms):
        var any = false
        for term in terms where try holds(term, pins: pins) { any = true }
        return any
      case let .selected(axis, value):
        return selection[axis] == value
      case let .predicate(variable, comparison, value):
        return comparison.holds(try self.variable(variable, pins: pins), value)
    }
  }

  // MARK: Limits

  /// Refuses this calculation of an identity when it is beyond a limit that bounds it, or under
  /// ``LimitPolicy/warn`` records the limit.
  func enforce(_ identity: String) throws(Refusal) {
    let key = EnforcedKey(identity: identity, mode: mode)
    guard !enforced.value.contains(key) else { return }
    enforced.value.insert(key)
    for limit in package.limits[configuration] ?? [] where try isBounding(limit, identity: identity)
    {
      try check(limit)
    }
  }

  private func isBounding(_ limit: PackageLimit, identity: String) throws(Refusal) -> Bool {
    guard let bounds = limit.bounds, !unbounded.contains(bounds),
      limit.identities.contains(identity), matches(limit.conditions, selection),
      embodied.map({ limit.isEmbodied($0) }) ?? true,
      !limit.ifGiven || gives(bounds)
    else { return false }
    return try passes(limit.where, pins: [:])
  }

  private func gives(_ name: String) -> Bool {
    if isSupplied(name, pins: [:]) { return true }
    guard let (first, second) = Vocabulary.derived[name] else { return false }
    return isSupplied(first, pins: [:]) && isSupplied(second, pins: [:])
  }

  /// The refusal to give for `error`: when it is for want of data and this calculation was found
  /// beyond a limit, the refusal ``LimitPolicy/refuse`` gives for the first such limit; otherwise
  /// `error` itself.
  func refusal(replacing error: Refusal) -> Refusal {
    guard error.isWantOfData, let first = exceeded.value.first else { return error }
    return first.refusal
  }

  private func check(_ limit: PackageLimit) throws(Refusal) {
    guard let bounds = limit.bounds else { return }
    let checking = byLookup
    let value = try checking.variable(bounds, pins: [:])
    let bound: Double
    switch limit.value {
      case .number(let number): bound = number
      case .identity(let identity): bound = try checking.value(identity)
    }
    if limit.isWithin(value, limit: bound) { return }
    let refusal = refusal(beyond: limit, bounds: bounds, value: value, bound: bound)
    guard limitPolicy == .warn else { throw refusal }
    let exceedance = LimitExceedance(
      name: limit.name,
      variable: bounds,
      value: value,
      limit: bound,
      unit: limit.unit,
      side: limit.side,
      requires: limit.requires.sorted(),
      excludes: limit.excludes.sorted(),
      sources: limit.sources
    )
    if !exceeded.value.contains(where: { $0.limit == exceedance }) {
      exceeded.value.append((exceedance, refusal))
    }
  }

  private func refusal(
    beyond limit: PackageLimit,
    bounds: String,
    value: Double,
    bound: Double
  ) -> Refusal {
    var unless = ""
    if embodied == nil, !limit.modifications.isEmpty {
      let requires = limit.requires.sorted().joined(separator: ", ")
      let excludes = limit.excludes.sorted().joined(separator: ", ")
      unless =
        " (it applies with \(requires.isEmpty ? "no modification required" : requires)"
        + (excludes.isEmpty ? "" : " and without \(excludes)")
        + "; state the embodied modifications if they differ)"
    }
    return Refusal(
      .limit(name: limit.name),
      "\(limit.name): \(bounds) \(value.formatted) is beyond the \(limit.side ?? "limit") of \(bound.formatted) \(limit.unit)\(unless) (\(limit.sources.joined(separator: "; ")))"
    )
  }

  // MARK: Modifiers

  private func outputModifiers(_ identity: String) -> [Modifier] {
    guard modifiers else { return [] }
    return package.modifiers.filter {
      !$0.correctsInput
        && (($0.target == identity && $0.produces == nil) || $0.produces == identity)
    }
  }

  private func inputModifiers(_ identity: String, name: String) -> [Modifier] {
    guard modifiers else { return [] }
    return package.modifiers.filter {
      $0.correctsInput && $0.targetIdentity == identity && $0.targetVariable == name
    }
  }

  private func run(
    _ modifiers: [Modifier],
    start: Double,
    pins: Pins,
    until: Int?,
    origin: Self? = nil
  ) throws(Refusal) -> Double {
    var applicable = [Modifier]()
    for modifier in modifiers where try applies(modifier, pins: pins) {
      applicable.append(modifier)
    }
    var running = start
    for stage in Set(applicable.map(\.stage)).sorted() {
      if let until, stage > until { break }
      running = try self.stage(
        applicable.filter { $0.stage == stage },
        start: running,
        pins: pins,
        origin: origin
      )
    }
    return running
  }

  private func applies(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard matches(modifier.when, selection),
      Set(modifier.withDocuments).isSubset(of: package.configurationDocuments[configuration] ?? []),
      try fromDocuments(modifier, pins: pins)
    else { return false }
    return try passes(modifier.where, pins: pins)
  }

  private func fromDocuments(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard !modifier.documents.isEmpty else { return true }
    let documents = try documents(modifier.targetIdentity, pins: pins)
    return !documents.isEmpty && documents.isSubset(of: modifier.documents)
  }

  private func stage(
    _ modifiers: [Modifier],
    start: Double,
    pins: Pins,
    origin: Self?
  ) throws(Refusal) -> Double {
    var amounts = [Double]()
    for modifier in modifiers { amounts.append(try amount(modifier, pins: pins, origin: origin)) }
    let operations = Set(modifiers.map(\.operation))
    let names = modifiers.map(\.name)
    if operations.contains(.replace) {
      guard modifiers.count == 1 else {
        throw Refusal(
          .invalidPackage,
          "A replace must be alone in its stage, but \(names) share stage \(modifiers[0].stage)"
        )
      }
      return try replacement(modifiers[0], start: start, pins: pins)
    }
    if operations.contains(.scale) {
      guard operations == [.scale] else {
        throw Refusal(
          .invalidPackage,
          "A scale shares a stage only with scales, but \(names) share stage \(modifiers[0].stage)"
        )
      }
      var product = 1.0
      for modifier in modifiers { product *= try modifierValue(modifier, pins: pins) }
      if product < 1 { try Self.refuseDecreasingNoLimit(names, start: start) }
      return start * product
    }
    var shares = [Double]()
    for (modifier, amount) in zip(modifiers, amounts) {
      shares.append(try share(modifier, amount: amount, pins: pins))
    }
    try Self.refuseTakingAll(modifiers, shares: shares)
    if shares.contains(where: { $0 < 0 }), try correctsDistance(modifiers[0], pins: pins) {
      try Self.refuseTakingWholeDistance(modifiers, shares: shares, start: start)
    }
    var contributions = [(name: String, amount: Double)]()
    for (modifier, share) in zip(modifiers, shares) where share != 0 {
      contributions.append(
        (
          modifier.name,
          try contribution(modifier, share: share, start: start, pins: pins, origin: origin)
        )
      )
    }
    let decreasing = contributions.filter { $0.amount < 0 }.map(\.name)
    if !decreasing.isEmpty { try Self.refuseDecreasingNoLimit(decreasing, start: start) }
    return start + compensatedSum(contributions.map(\.amount))
  }

  private func correctsDistance(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard !modifier.correctsInput else { return false }
    let corrected = modifier.produces ?? modifier.targetIdentity
    return try sources(corrected, pins: pins).contains { Vocabulary.lengths.contains($0.unit) }
  }

  private func share(_ modifier: Modifier, amount: Double, pins: Pins) throws(Refusal) -> Double {
    if amount == 0 { return 0 }
    let value = try modifierValue(modifier, pins: pins)
    guard let driver = modifier.driver else { return value * amount }
    return driver.share(value, amount: amount)
  }

  private func contribution(
    _ modifier: Modifier,
    share: Double,
    start: Double,
    pins: Pins,
    origin: Self?
  ) throws(Refusal) -> Double {
    if modifier.operation == .add { return share }
    return try basis(modifier.basis, start: start, pins: pins, origin: origin) * share
  }

  private func amount(_ modifier: Modifier, pins: Pins, origin: Self?) throws(Refusal) -> Double {
    guard let driver = modifier.driver, driver.per != nil || driver.isLimited else { return 1 }
    if modifier.operation == .scale, driver.per != nil {
      throw Refusal(.invalidPackage, "\(modifier.name): a scale's driver can only be a step")
    }
    var value = try variable(driver.variable, pins: pins)
    if driver.cumulative, let origin { value -= try origin.variable(driver.variable, pins: pins) }
    guard driver.isWithin(value) else {
      let side: Refusal.Side = driver.limits.0.map { value < $0 } ?? false ? .below : .above
      if reader == .equation, driver.per != nil,
        let worsens = Vocabulary.worsens(driver.variable, toward: side),
        let limit = side == .below ? driver.limits.0 : driver.limits.1
      {
        guard worsens else {
          readings.value.clampedCorrections[modifier.name] = side
          return driver.amount(limit)
        }
        readings.value.corrections[modifier.name] = side
        return driver.amount(value)
      }
      throw Refusal(
        .outsideEnvelope(side),
        "\(modifier.name): the correction is published for \(driver.variable) \(driver.limitsText), not \(value.formatted)"
      )
    }
    return driver.amount(value)
  }

  private func modifierValue(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Double {
    switch modifier.value {
      case .number(let number): number
      case .identity(let identity): try interpolating.value(identity, pins: pins)
    }
  }

  private func basis(
    _ basis: Basis?,
    start: Double,
    pins: Pins,
    origin: Self?
  ) throws(Refusal) -> Double {
    guard let basis else { return start }
    let pins = pins.merging(basis.pinned) { $1 }
    if let origin {
      return try segment(basis.table, origin: origin, pins: pins, until: basis.afterStage ?? 0)
    }
    guard let afterStage = basis.afterStage else { return try printed(basis.table, pins: pins) }
    return try value(basis.table, pins: pins, until: afterStage)
  }

  private func replacement(_ modifier: Modifier, start: Double, pins: Pins) throws(Refusal)
    -> Double
  {
    switch modifier.value {
      case .number(let number): number
      case .identity(let identity):
        try interpolating.value(identity, pins: pins.merging([modifier.reference: start]) { $1 })
    }
  }

  /// The one distinct item among `names`, returning its declaration from `items`.
  private func single<T>(_ names: [String], identity: String, in items: [T]) throws(Refusal) -> T {
    var seen = [String]()
    for name in names where !seen.contains(name) { seen.append(name) }
    guard seen.count <= 1, let first = items.first else {
      throw Refusal(.invalidPackage, "\(identity) is defined more than once: \(seen)")
    }
    return first
  }
}

/// The key of a computed result: an identity, its pins, its last stage, and how tables are read.
struct ResultKey: Hashable {
  let identity: String
  let pins: Pins
  let until: Int?
  let mode: ReadMode
  let reader: TableReader
}

/// The key of a limit check already made.
struct EnforcedKey: Hashable {
  let identity: String
  let mode: ReadMode
}

/// The key of an evaluation in progress: its result's key and the selection it runs under, which a
/// combination's `under` values change while sharing the evaluations in progress.
struct ActiveKey: Hashable {
  let result: ResultKey
  let selection: VariationValues
}

/// A mutable value shared by the copies of an ``Evaluation`` that share it.
final class Box<Value> {
  var value: Value

  init(_ value: Value) { self.value = value }
}
