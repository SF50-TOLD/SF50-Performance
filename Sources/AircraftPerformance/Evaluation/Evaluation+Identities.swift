extension Evaluation {
  /// An identity's running value after its modifiers' stages up to `until` (all when nil).
  func reading(_ identity: String, pins: Pins = [:], until: Int? = nil) throws(Refusal)
    -> QualifiedValue
  {
    if let given = given[identity] { return givenReading(given, identity: identity) }
    let key = ResultKey(identity: identity, pins: pins, until: until, mode: mode, reader: reader)
    if let result = results.value[key] {
      if let trace = traces.value[key] { record { $0.merge(trace) } }
      return result
    }
    let running = ActiveKey(result: key, selection: selection)
    guard !active.value.contains(running) else {
      throw Refusal(.invalid, "\(identity) depends on itself")
    }
    active.value.insert(running)
    defer { active.value.remove(running) }
    let (result, trace) = try traced { () throws(Refusal) in
      try computed(identity, pins: pins, until: until)
    }
    results.value[key] = result
    traces.value[key] = trace
    record { $0.merge(trace) }
    return result
  }

  private func computed(_ identity: String, pins: Pins, until: Int?) throws(Refusal)
    -> QualifiedValue
  {
    try refuse(identity, pins: pins)
    if pins.isEmpty { try enforce(identity) }
    let result: QualifiedValue
    if let band = try band(identity, pins: pins) {
      result = try interpolated(band, pins: pins) { end, pinned throws(Refusal) in
        try end.reading(identity, pins: pinned, until: until)
      }
    } else if let combination = try selfCombination(identity, pins: pins) {
      result = try combine(combination, pins: pins) { other throws(Refusal) in
        try other.reading(identity, pins: pins, until: until)
      }
    } else {
      result = try run(
        outputModifiers(identity),
        start: try printed(identity, pins: pins),
        pins: pins,
        until: until
      )
    }
    if pins.isEmpty, until == nil { try enforceResult(identity, result) }
    return result
  }

  /// An identity's value before its own modifiers.
  func printed(_ identity: String, pins: Pins) throws(Refusal) -> QualifiedValue {
    if let given = given[identity] { return givenReading(given, identity: identity) }
    try refuse(identity, pins: pins)
    if let band = try band(identity, pins: pins) {
      return try interpolated(band, pins: pins) { end, pinned throws(Refusal) in
        try end.printed(identity, pins: pinned)
      }
    }
    if let table = try table(identity, pins: pins) { return try lookup(table, pins: pins) }
    if !combinations(producing: identity).isEmpty {
      guard let combination = try applicableCombination(identity, pins: pins) else {
        throw missing(identity)
      }
      return try combine(combination, pins: pins) { other throws(Refusal) in
        try other.printed(identity, pins: pins)
      }
    }
    let solutions = package.solutions(producing: identity)
    if !solutions.isEmpty {
      let applicable = solutions.filter { matches($0.when, selection) }
      guard !applicable.isEmpty else { throw missing(identity) }
      return try solved(
        try single(applicable.map(\.name), identity: identity, in: applicable),
        pins: pins
      )
    }
    let producers = modifiers(producing: identity)
    if !producers.isEmpty { return try producedFrom(producers, identity: identity, pins: pins) }
    throw missing(identity)
  }

  private func givenReading(_ value: Double, identity: String) -> QualifiedValue {
    QualifiedValue(value, unit: package.identityUnit(identity))
  }

  /// The statuses of the marks that apply to an identity: the modifiers that change no value.
  func marked(_ identity: String, pins: Pins) throws(Refusal) -> Set<StatusContribution> {
    var marks = Set<StatusContribution>()
    for modifier in outputModifiers(identity) where modifier.isMark {
      guard try applies(modifier, pins: pins) else { continue }
      record(applied: modifier)
      marks.formUnion(StatusContribution.declared(modifier.status, .modifier, modifier.name))
    }
    return marks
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

  private func combinations(producing identity: String) -> [Combination] {
    package.combinations(producing: identity).filter { $0.isFor(reader) }
  }

  private func modifiers(producing identity: String) -> [Modifier] {
    package.modifiers.filter { $0.produces == identity && $0.isFor(reader) }
  }

  /// The one combination producing an identity that applies here, if any.
  private func applicableCombination(_ identity: String, pins: Pins) throws(Refusal)
    -> Combination?
  {
    var applicable = [Combination]()
    for combination in combinations(producing: identity)
    where try combinationApplies(combination, pins: pins) {
      applicable.append(combination)
    }
    guard !applicable.isEmpty else { return nil }
    return try single(applicable.map(\.name), identity: identity, in: applicable)
  }

  private func combinationApplies(_ combination: Combination, pins: Pins) throws(Refusal) -> Bool {
    guard matches(combination.when, selection), includes(combination.withDocuments) else {
      return false
    }
    guard try passes(combination.where, pins: pins) else { return false }
    return try fromCombinedDocuments(combination, pins: pins)
  }

  private func fromCombinedDocuments(
    _ combination: Combination,
    pins: Pins
  ) throws(Refusal) -> Bool {
    guard !combination.documents.isEmpty else { return true }
    let evaluation = try under(combination.under)
    let combined = Set(package.combinations.filter { $0.isFor(reader) }.map(\.produces))
    var read = Set<String>()
    var readFromNoTable = false
    for identity in combination.of where package.identityNames.contains(identity) {
      let documents = try evaluation.documents(identity, pins: pins)
      read.formUnion(documents)
      if documents.isEmpty, !combined.contains(identity) { readFromNoTable = true }
    }
    return !readFromNoTable && read.isSubset(of: combination.documents)
  }

  /// Whether the configuration includes every one of `documents`.
  func includes(_ documents: [String]) -> Bool {
    Set(documents).isSubset(of: package.configurationDocuments[configuration] ?? [])
  }

  /// The documents of the tables an identity is read from under this selection.
  func documents(_ identity: String, pins: Pins) throws(Refusal) -> Set<String> {
    Set(try sources(identity, pins: pins).map(\.document))
  }

  /// The tables an identity is read from under this selection: within a band, those its ends read;
  /// else its own table; else, for an identity modifiers produce, their target's; none for an identity
  /// only a combination or a solution gives.
  func sources(_ identity: String, pins: Pins) throws(Refusal) -> [PackageTable] {
    if let band = try band(identity, pins: pins) {
      var tables = [PackageTable]()
      for (end, pinned) in try ends(band, pins: pins) {
        tables += try end.sources(identity, pins: pinned)
      }
      return tables
    }
    if let table = try table(identity, pins: pins) { return [table] }
    let targets = modifiers(producing: identity).map(\.target)
    guard !targets.isEmpty else { return [] }
    return try sources(try single(targets, identity: identity, in: targets), pins: pins)
  }

  func band(_ identity: String, pins: Pins) throws(Refusal) -> Interpolation? {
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
        "\(identity): \(spanning.map(\.name)) all apply under \(selection.listed)"
      )
    }
    return spanning.first
  }

  func interpolated(
    _ band: Interpolation,
    pins: Pins,
    read: (Self, Pins) throws(Refusal) -> QualifiedValue
  ) throws(Refusal) -> QualifiedValue {
    let value = try variable(band.variable, pins: pins)
    let status = StatusContribution.declared(band.status, .interpolation, band.name)
    let isYesOrNo = package.yesOrNo.contains(band.identity)
    if mode == .grid, !isYesOrNo {
      let point = try PackageTable.conservative(
        band.variable,
        value,
        keys: [band.between.0, band.between.1],
        side: package.variables[band.variable]?.worse
      )
      let (evaluation, pinned) = try end(band, value: point, pins: pins)
      let result = try read(evaluation, pinned).joined(status)
      record(applied: band, before: result.value, after: result.value)
      return result
    }
    let ends = try ends(band, pins: pins)
    var result = try read(ends[0].0, ends[0].1)
    let high = try read(ends[1].0, ends[1].1)
    let below = result.value, above = high.value
    result = result.joined(high.contributions, status)
    if isYesOrNo {
      result.value = min(below, above)
    } else if below.isInfinite || above.isInfinite {
      guard below == above else {
        throw Refusal(
          .outsideEnvelope(.within),
          "\(band.identity): \(band.variable) \(value.formatted) lies between a printed limit and none (\(band.name))"
        )
      }
    } else {
      result.value = band.interpolate(value, below: below, above: above)
    }
    record(applied: band, before: below, after: result.value)
    return result
  }

  /// This calculation at each of a band's printed values, lower first, as ``end(_:value:pins:)`` sets it.
  private func ends(_ band: Interpolation, pins: Pins) throws(Refusal) -> [(Self, Pins)] {
    let low = try end(band, value: band.between.0, pins: pins)
    let high = try end(band, value: band.between.1, pins: pins)
    return [low, high]
  }

  /// This calculation at one of a band's printed values, read without checking the limits on the
  /// identity's own result, which bound the interpolated value, nor those on the band's input where
  /// the band's ends may lie beyond them or only warnings are wanted, the input itself being checked.
  func end(
    _ band: Interpolation,
    value: Double,
    pins: Pins
  ) throws(Refusal) -> (Self, Pins) {
    var (evaluation, pinned) = try at(band.variable, value: value, pins: pins)
    evaluation.unbounded.insert(band.identity)
    if band.endsBeyondLimits || limitPolicy == .warn { evaluation.unbounded.insert(band.variable) }
    return (evaluation, pinned)
  }

  private func at(_ name: String, value: Double, pins: Pins) throws(Refusal) -> (Self, Pins) {
    guard !package.identityNames.contains(name) else {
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

  func lookup(_ table: PackageTable, pins: Pins) throws(Refusal) -> QualifiedValue {
    record(read: table)
    let inputs = try inputs(of: table, pins: pins)
    let uncorrected = table.uncorrected(inputs)
    do {
      return try read(table, at: inputs, uncorrected: uncorrected)
    } catch {
      throw error.giving(uncorrected)
    }
  }

  private func read(
    _ table: PackageTable,
    at inputs: [QualifiedValue],
    uncorrected: [String: Double]
  ) throws(Refusal) -> QualifiedValue {
    let point = inputs.map(\.value)
    let contributions = inputs.reduce(into: Set()) { $0.formUnion($1.contributions) }
    guard reader == .equation, let equation = table.equation else {
      if reader == .equation, !table.inputs.isEmpty { readings.value.uncovered.insert(table.key) }
      let read = try table.read(point, mode: mode)
      try record(held: point, of: table, uncorrected: uncorrected)
      return QualifiedValue(read.value, unit: table.unit, contributions: contributions)
        .joined(table.contributions(cells: read.cells))
    }
    let read = try equationValue(
      table,
      equation: equation,
      point: point,
      uncorrected: uncorrected
    )
    let cells = table.cellsWithStatus(at: point, mode: mode)
    var result = QualifiedValue(read.value, unit: table.unit, contributions: contributions)
      .joined(table.contributions(cells: cells))
    if read.reading?.isOutsideData == true {
      result.contributions.insert(StatusContribution(.estimated, .table, table.key))
    }
    return result
  }

  /// The value of each input of a table to look up. A table that can't be read is refused as that,
  /// rather than for an input it lacks.
  private func inputs(of table: PackageTable, pins: Pins) throws(Refusal) -> [QualifiedValue] {
    do {
      return try point(of: table, pins: pins)
    } catch {
      if error.missingInput != nil { try table.checkCells() }
      throw error
    }
  }

  /// The value of each of a table's inputs, in the table's order.
  func point(of table: PackageTable, pins: Pins) throws(Refusal) -> [QualifiedValue] {
    try table.inputs.map { name throws(Refusal) in try tableInput(table, name: name, pins: pins) }
  }

  private func tableInput(_ table: PackageTable, name: String, pins: Pins) throws(Refusal)
    -> QualifiedValue
  {
    guard let values = table.categorical[name] else {
      return try correctedInput(table.identity, name: name, pins: pins)
    }
    guard let selected = selection.onlyValue(on: name),
      let index = values.firstIndex(of: selected)
    else {
      throw Refusal(
        .noData,
        "\(table.identity) (\(table.key)) takes \(name), which the selection doesn't set"
      )
    }
    return QualifiedValue(Double(index))
  }

  /// A combination's rule applied to its operands' values under its `under` values; `own` reads the
  /// identity it produces, where it combines that identity too.
  private func combine(
    _ combination: Combination,
    pins: Pins,
    own: (Self) throws(Refusal) -> QualifiedValue
  ) throws(Refusal) -> QualifiedValue {
    let evaluation = try under(combination.under)
    var operands = [QualifiedValue]()
    for name in combination.of {
      operands.append(
        name == combination.produces
          ? try own(evaluation) : try evaluation.operand(name, pins: pins)
      )
    }
    var beside = [QualifiedValue]()
    for name in combination.rule.inputs {
      beside.append(try evaluation.variableReading(name, pins: pins))
    }
    let unit = try combination.resultUnit(operands.map(\.unit))
    let values = operands.map(\.value)
    let result =
      combination.rule == .trueAirspeed
      ? combination.coefficient * (try trueAirspeed(combination, values + beside.map(\.value)))
      : try combination.apply(values)
    guard !result.isNaN else {
      throw Refusal(
        .invalid,
        "\(combination.name): \(combination.rule.rawValue) of \(values) has no value"
      )
    }
    let own = combination.of.firstIndex(of: combination.produces) ?? 0
    record(applied: combination, before: values[own], after: result)
    return QualifiedValue(
      result,
      unit: unit,
      contributions: StatusContribution.declared(
        combination.status,
        .combination,
        combination.name
      )
    )
    .joined(combination.contributions(of: operands))
    .joined(beside.map { $0.toward(combination.coefficient) })
  }

  /// One of a combination's or solution's operands: an identity's reading, else the user's input, in
  /// its declared unit.
  func operand(_ name: String, pins: Pins) throws(Refusal) -> QualifiedValue {
    if package.identityNames.contains(name) { return try reading(name, pins: pins) }
    var reading = try variableReading(name, pins: pins)
    reading.unit = try package.unit(name)
    return reading
  }

  /// The true airspeed of a calibrated airspeed, both in knots, at a pressure altitude and
  /// temperature in the units the package declares, given in that order.
  private func trueAirspeed(_ combination: Combination, _ values: [Double]) throws(Refusal)
    -> Double
  {
    let altitudeUnit = try requiredUnit(["altitude"])
    let temperatureUnit = try requiredUnit(["temperature", "isa-deviation"])
    do {
      return try Atmosphere.trueAirspeed(
        calibrated: values[0],
        altitude: values[1],
        altitudeUnit: altitudeUnit,
        temperature: values[2],
        temperatureUnit: temperatureUnit
      )
    } catch {
      throw Refusal(.invalid, "\(combination.name): \(error.message), so it has no value")
    }
  }

  /// This calculation with `values` chosen in place of the selection's and the selection resolved
  /// again, or itself when there are none. It shares the evaluations in progress, so a cycle through
  /// it is still refused, but not the results, since limits on a variation axis aren't checked in it.
  func under(_ values: VariationValues) throws(Refusal) -> Self {
    let isSelected = values.allSatisfy { selection[$0.key] == [$0.value] }
    if values.isEmpty || (isSelected && isSubstituted) { return self }
    var copy = self
    copy.isSubstituted = true
    copy.results = Box([:])
    copy.enforced = Box([])
    if isSelected { return copy }
    copy.choices = choices.merging(values.mapValues(VariationChoice.one)) { $1 }
    copy.selection =
      try package.resolve(copy.choices, configuration: configuration, airframe: airframe).values
    return copy
  }

  private func producedFrom(
    _ producers: [Modifier],
    identity: String,
    pins: Pins
  ) throws(Refusal) -> QualifiedValue {
    guard modifiers else {
      throw Refusal(.invalid, "\(identity) is produced by modifiers, which are off")
    }
    let targets = producers.map(\.target)
    return try reading(try single(targets, identity: identity, in: targets), pins: pins)
  }

  func missing(_ identity: String) -> Refusal {
    if package.identityNames.contains(identity) {
      return Refusal(
        .noData,
        "No table gives \(identity) in \(configuration) under \(selection.listed)"
      )
    }
    return Refusal(.invalid, "The package defines no \(identity)")
  }
}

extension PackageTable {
  /// What each of the table's inputs that corrections changed was before them, by name, from the
  /// readings of its inputs in order.
  func uncorrected(_ readings: [QualifiedValue]) -> [String: Double] {
    Dictionary(
      uniqueKeysWithValues: zip(inputs, readings).compactMap { name, reading in
        reading.uncorrected.map { (name, $0) }
      }
    )
  }
}
