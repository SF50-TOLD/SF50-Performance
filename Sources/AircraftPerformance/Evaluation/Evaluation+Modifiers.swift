extension Evaluation {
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
    guard taken > 0, taken >= start else { return }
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

  func outputModifiers(_ identity: String) -> [Modifier] {
    modifiers ? package.outputModifiers(of: identity).filter { $0.isFor(reader) } : []
  }

  func inputModifiers(_ identity: String, name: String) -> [Modifier] {
    guard modifiers else { return [] }
    return package.inputModifiers(of: identity, variable: name).filter { $0.isFor(reader) }
  }

  func run(
    _ modifiers: [Modifier],
    start: QualifiedValue,
    pins: Pins,
    until: Int?,
    origin: Self? = nil
  ) throws(Refusal) -> QualifiedValue {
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

  func applies(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard matches(modifier.when, selection),
      includes(modifier.withDocuments),
      try fromDocuments(modifier, pins: pins)
    else {
      try record(skipped: modifier, afterTests: false, pins: pins)
      return false
    }
    guard try passes(modifier.where, pins: pins) else {
      try record(skipped: modifier, afterTests: true, pins: pins)
      return false
    }
    return try !boundsUnheldReading(modifier, pins: pins)
  }

  /// Whether a modifier is the bound a figure has where its table holds an input at a printed edge,
  /// and the table is read by its equation beyond that edge, where nothing printed vouches for the
  /// bound. An equation read at the edge gives a held figure, which the bound describes.
  private func boundsUnheldReading(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard reader == .equation, modifier.isMark, modifier.status.isBound else { return false }
    let tested = Set(modifier.where.flatMap(\.variables))
    let tables = try sources(modifier.target, pins: pins)
    for table in tables {
      let held = tested.intersection(table.hold.keys)
      guard !held.isEmpty, let equation = table.equation else { return false }
      let inputs = try point(of: table, pins: pins)
      let reading = try equationValue(
        table,
        equation: equation,
        point: inputs.map(\.value),
        uncorrected: table.uncorrected(inputs)
      ).reading
      guard let reading, held.isDisjoint(with: reading.clampedToEdge) else { return false }
    }
    return !tables.isEmpty
  }

  private func fromDocuments(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard !modifier.documents.isEmpty else { return true }
    let documents = try documents(modifier.targetIdentity, pins: pins)
    return !documents.isEmpty && documents.isSubset(of: modifier.documents)
  }

  /// The running value after one stage. It carries the start's statuses, every modifier's, and those
  /// of what the modifiers read.
  private func stage(
    _ modifiers: [Modifier],
    start: QualifiedValue,
    pins: Pins,
    origin: Self?
  ) throws(Refusal) -> QualifiedValue {
    var amounts = [QualifiedValue]()
    for modifier in modifiers { amounts.append(try amount(modifier, pins: pins, origin: origin)) }
    var result = start
    for (modifier, amount) in zip(modifiers, amounts) {
      record(applied: modifier)
      result = result.joined(
        StatusContribution.declared(modifier.status, .modifier, modifier.name),
        amount.contributions
      )
    }
    let operations = Set(modifiers.map(\.operation))
    let names = modifiers.map(\.name)
    if operations.contains(.replace) {
      guard modifiers.count == 1 else {
        throw Refusal(
          .invalidPackage,
          "A replace must be alone in its stage, but \(names) share stage \(modifiers[0].stage)"
        )
      }
      let replaced = try replacement(modifiers[0], start: result, pins: pins)
      record(modifiers[0], before: result.value, after: replaced.value)
      return replaced
    }
    if operations.contains(.scale) {
      guard operations == [.scale] else {
        throw Refusal(
          .invalidPackage,
          "A scale shares a stage only with scales, but \(names) share stage \(modifiers[0].stage)"
        )
      }
      return try scaled(modifiers, start: result, pins: pins)
    }
    return try corrected(
      modifiers,
      amounts: amounts.map(\.value),
      start: result,
      pins: pins,
      origin: origin
    )
  }

  private func scaled(_ modifiers: [Modifier], start: QualifiedValue, pins: Pins)
    throws(Refusal) -> QualifiedValue
  {
    var factors = [QualifiedValue]()
    for modifier in modifiers { factors.append(try modifierValue(modifier, pins: pins)) }
    let factor = factors.reduce(1) { $0 * $1.value }
    if factor < 1 { try Self.refuseDecreasingNoLimit(modifiers.map(\.name), start: start.value) }
    var result = start.joined(QualifiedValue.productContributions(factors, multiplier: start.value))
    var product = 1.0
    for (modifier, factor) in zip(modifiers, factors) {
      let before = start.value * product
      product *= factor.value
      record(modifier, before: before, after: start.value * product)
    }
    result.value *= factor
    return result
  }

  /// The start plus what every `fraction` and `add` modifier contributes at its driver's amount.
  private func corrected(
    _ modifiers: [Modifier],
    amounts: [Double],
    start: QualifiedValue,
    pins: Pins,
    origin: Self?
  ) throws(Refusal) -> QualifiedValue {
    var shares = [QualifiedValue]()
    for (modifier, amount) in zip(modifiers, amounts) {
      shares.append(try share(modifier, amount: amount, pins: pins))
    }
    let values = shares.map(\.value)
    try Self.refuseTakingAll(modifiers, shares: values)
    if values.contains(where: { $0 < 0 }), try correctsDistance(modifiers[0], pins: pins) {
      try Self.refuseTakingWholeDistance(modifiers, shares: values, start: start.value)
    }
    var changes = [(name: String, change: QualifiedValue)]()
    for (index, modifier) in modifiers.enumerated() {
      let change = try contribution(
        modifier,
        amount: amounts[index],
        share: shares[index],
        start: start.value,
        pins: pins,
        origin: origin
      )
      changes.append((modifier.name, change))
    }
    let decreasing = changes.filter { $0.change.value < 0 }.map(\.name)
    if !decreasing.isEmpty { try Self.refuseDecreasingNoLimit(decreasing, start: start.value) }
    var result = changes.reduce(start) { $0.joined($1.change.contributions) }
    let added = changes.map(\.change.value)
    for (index, modifier) in modifiers.enumerated() {
      record(
        modifier,
        before: start.value + compensatedSum(Array(added[..<index])),
        after: start.value + compensatedSum(Array(added[...index]))
      )
    }
    result.value += compensatedSum(added)
    return result
  }

  private func correctsDistance(_ modifier: Modifier, pins: Pins) throws(Refusal) -> Bool {
    guard !modifier.correctsInput else { return false }
    let corrected = modifier.produces ?? modifier.targetIdentity
    return try sources(corrected, pins: pins).contains { Vocabulary.lengths.contains($0.unit) }
  }

  /// A `fraction` or `add` modifier's value times its driver's amount, rounded as the driver says,
  /// with the value's statuses.
  private func share(_ modifier: Modifier, amount: Double, pins: Pins) throws(Refusal)
    -> QualifiedValue
  {
    if amount == 0 { return QualifiedValue(0) }
    var share = try modifierValue(modifier, pins: pins)
    share.value =
      modifier.driver?.share(share.value, amount: amount) ?? share.value * amount
    return share
  }

  /// What a `fraction` or `add` modifier adds to the stage's starting value: its share, for a
  /// fraction times its basis. A basis isn't read for a share of zero, whose value then contributes
  /// as to a positive one. The start's statuses are the stage's already, so a fraction of it doesn't
  /// add them again.
  private func contribution(
    _ modifier: Modifier,
    amount: Double,
    share: QualifiedValue,
    start: Double,
    pins: Pins,
    origin: Self?
  ) throws(Refusal) -> QualifiedValue {
    if modifier.operation == .add || share.value == 0 {
      return QualifiedValue(share.value, contributions: share.toward(amount))
    }
    guard let basis = modifier.basis else {
      return QualifiedValue(start * share.value, contributions: share.toward(start * amount))
    }
    let read = try self.basis(basis, pins: pins, origin: origin)
    return QualifiedValue(read.value * share.value)
      .joined(share.toward(read.value * amount), read.toward(share.value))
  }

  /// The driver's amount, with the statuses of the input it is computed from: 1 with no driver or a
  /// step, whose limits only test its input.
  private func amount(_ modifier: Modifier, pins: Pins, origin: Self?) throws(Refusal)
    -> QualifiedValue
  {
    guard let driver = modifier.driver, driver.per != nil || driver.isLimited else {
      return QualifiedValue(1)
    }
    if modifier.operation == .scale, driver.per != nil {
      throw Refusal(.invalidPackage, "\(modifier.name): a scale's driver can only be a step")
    }
    var read = try variableReading(driver.variable, pins: pins)
    if driver.cumulative, let origin {
      let start = try origin.variableReading(driver.variable, pins: pins)
      read.value -= start.value
      read = read.joined(start.toward(-1))
    }
    let value = read.value
    let statuses = driver.per == nil ? [] : read.contributions
    guard driver.isWithin(value) else {
      let side: Refusal.Side = driver.limits.0.map { value < $0 } ?? false ? .below : .above
      if reader == .equation, driver.per != nil,
        let worsens = try worseSide(of: driver, for: modifier, pins: pins)?.worsens(toward: side),
        let limit = side == .below ? driver.limits.0 : driver.limits.1
      {
        if worsens {
          readings.value.corrections[modifier.name] = side
        } else {
          readings.value.clampedCorrections[modifier.name] = side
        }
        return QualifiedValue(driver.amount(worsens ? value : limit), contributions: statuses)
          .joined([StatusContribution(.estimated, .modifier, modifier.name)])
      }
      let isDifference = driver.cumulative && origin != nil
      throw Refusal(
        .outsideEnvelope(side),
        "\(modifier.name): the correction is published for \(driver.variable) \(driver.limitsText), not \(value.formatted)",
        outsideInput: isDifference ? nil : driver.outsideInput(value, side: side)
      )
    }
    return QualifiedValue(driver.amount(value), contributions: statuses)
  }

  /// The side of a driver's input on which the figure its modifier corrects worsens, or nil where the
  /// package gives none.
  private func worseSide(of driver: Driver, for modifier: Modifier, pins: Pins) throws(Refusal)
    -> WorseSide?
  {
    let phases = try phases(of: modifier.targetIdentity, pins: pins)
    guard !phases.contains(where: \.hasOwnWorseSides) else { return nil }
    return package.variables[driver.variable]?.worse
  }

  /// The phases of the tables that give an identity, or where none does by itself, the one it is
  /// named for.
  private func phases(of identity: String, pins: Pins) throws(Refusal) -> [Phase] {
    let tables = try sources(identity, pins: pins)
    guard tables.isEmpty else { return tables.compactMap(\.phase) }
    return Identity(rawValue: identity).phase.map { [$0] } ?? []
  }

  private func modifierValue(_ modifier: Modifier, pins: Pins) throws(Refusal) -> QualifiedValue {
    switch modifier.value {
      case .number(let number): QualifiedValue(number)
      case .identity(let identity): try interpolating.reading(identity, pins: pins)
    }
  }

  private func basis(_ basis: Basis, pins: Pins, origin: Self?) throws(Refusal) -> QualifiedValue {
    let pins = pins.merging(basis.pinned) { $1 }
    if let origin {
      return try segment(basis.table, origin: origin, pins: pins, until: basis.afterStage ?? 0)
    }
    guard let afterStage = basis.afterStage else { return try printed(basis.table, pins: pins) }
    return try reading(basis.table, pins: pins, until: afterStage)
  }

  private func replacement(_ modifier: Modifier, start: QualifiedValue, pins: Pins)
    throws(Refusal) -> QualifiedValue
  {
    var result = start
    switch modifier.value {
      case .number(let number):
        result.value = number
      case .identity(let identity):
        let read = try interpolating.reading(
          identity,
          pins: pins.merging([modifier.reference: start.value]) { $1 }
        )
        result.value = read.value
        result.unit = read.unit ?? start.unit
        result = result.joined(read.contributions)
    }
    return result
  }

  /// The one distinct item among `names`, returning its declaration from `items`.
  func single<T>(_ names: [String], identity: String, in items: [T]) throws(Refusal) -> T {
    var seen = [String]()
    for name in names where !seen.contains(name) { seen.append(name) }
    guard seen.count <= 1, let first = items.first else {
      throw Refusal(.invalidPackage, "\(identity) is defined more than once: \(seen)")
    }
    return first
  }
}
