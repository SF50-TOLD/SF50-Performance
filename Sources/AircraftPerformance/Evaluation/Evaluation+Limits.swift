extension Evaluation {
  /// Refuses this calculation of an identity when it is beyond a limit that bounds it, other than
  /// one on its own result, which ``enforceResult(_:_:)`` checks, or under ``LimitPolicy/warn``
  /// records the limit.
  func enforce(_ identity: String) throws(Refusal) {
    if !isSubstituted { record { $0.identitiesBounded.insert(identity) } }
    let key = EnforcedKey(identity: identity, mode: mode)
    guard !enforced.value.contains(key) else { return }
    enforced.value.insert(key)
    for limit in package.limits[configuration] ?? []
    where !limit.boundsResult(of: identity) {
      try enforce(limit, on: identity)
    }
  }

  /// Checks one limit on an identity, on its `result` where the limit bounds that.
  private func enforce(_ limit: PackageLimit, on identity: String, result: Double? = nil)
    throws(Refusal)
  {
    if dependsOnOpenRunway(limit) {
      if mightBind(limit, identity) { recordOpen(limit, value: result) }
      return
    }
    try judge(limit) { () throws(Refusal) in
      guard try isBounding(limit, identity: identity) else { return }
      if let result {
        try check(limit, value: result)
      } else if case .values(let allowed) = limit.value {
        try checkSelected(limit, allowed: allowed)
      } else if let bounds = limit.bounds {
        try check(limit, value: try byLookup.variable(bounds, pins: [:]))
      }
    }
  }

  /// Refuses, or records, an identity's result beyond a limit on that identity itself.
  func enforceResult(_ identity: String, _ result: QualifiedValue) throws(Refusal) {
    for limit in package.limits[configuration] ?? [] where limit.boundsResult(of: identity) {
      try enforce(limit, on: identity, result: result.value)
    }
  }

  /// The limits on some identities that this calculation is beyond, found without computing them.
  /// Under ``LimitPolicy/warn``, a limit that can't be checked, as for want of an input, is
  /// undetermined.
  ///
  /// - Parameter results: The values to check limits on an identity's own result with.
  /// - Throws: A ``Refusal`` for a limit exceeded, or that can't be checked, under
  ///   ``LimitPolicy/refuse``.
  func exceedances(of identities: Set<String>, _ results: [String: Double]) throws(Refusal)
    -> [LimitExceedance]
  {
    let checking = detached
    for identity in identities.sorted() {
      for limit in package.limits[configuration] ?? [] {
        let result = limit.boundsResult(of: identity) ? results[identity] : nil
        guard result != nil || !limit.boundsResult(of: identity) else { continue }
        do {
          try checking.enforce(limit, on: identity, result: result)
        } catch {
          guard limitPolicy == .warn else { throw error }
          checking.record(limit, .undetermined(result, reason: error.message))
        }
      }
    }
    return checking.exceeded.value
  }

  /// Runs a limit's check. Under ``LimitPolicy/warn``, a limit whose check needs an identity that has
  /// no value, such as the one it bounds, is recorded as undetermined. An input the calculation lacks
  /// is still refused, so that it can be asked for. What a check reads isn't what the figure is
  /// computed from, so none of it is traced, and the variables are kept apart.
  private func judge(_ limit: PackageLimit, check: () throws(Refusal) -> Void) throws(Refusal) {
    do {
      let ((), trace) = try traced(check)
      variablesChecked.value.formUnion(trace.variablesRead)
    } catch let error where limitPolicy == .warn && (error.isWantOfData || error.isSelection) {
      record(limit, .undetermined(nil, reason: error.message))
    }
  }

  private func isBounding(_ limit: PackageLimit, identity: String) throws(Refusal) -> Bool {
    guard let bounds = limit.bounds, !unbounded.contains(bounds),
      limit.identities.contains(identity),
      !(limit.boundsAxis && isSubstituted),
      package.mightApply(limit, in: configuration, selection: selection, airframe: airframe),
      !limit.ifGiven || givesBounded(limit, bounds: bounds)
    else { return false }
    return try passes(limit.where, pins: [:])
  }

  /// Whether the calculation has what a limit bounds: a selected value on its axis, or a value for
  /// its variable.
  private func givesBounded(_ limit: PackageLimit, bounds: String) -> Bool {
    limit.boundsAxis ? selection[bounds] != nil : gives(bounds, pins: [:])
  }

  /// Whether the calculation has a value for a variable: pinned, produced, the user's or derived.
  func gives(_ name: String, pins: Pins) -> Bool {
    isSupplied(name, pins: pins) || isDerivable(name, pins: pins)
  }

  /// Checks a bounded variable's value against a limit. Under ``LimitPolicy/warn``, a limit whose
  /// value can't be found, or that the value found for it can't be relied on to judge, is recorded
  /// as undetermined.
  private func check(_ limit: PackageLimit, value: Double) throws(Refusal) {
    guard let bounds = limit.bounds, let side = limit.side else { return }
    let bound: Bound
    do {
      guard let found = try self.bound(of: limit) else { return }
      bound = found
    } catch let error where limitPolicy == .warn && error.kind != .invalidPackage {
      record(limit, .undetermined(value, reason: error.message))
      return
    }
    if limitPolicy == .warn, !bound.axesRead.isDisjoint(with: openRunwayAxes) {
      recordOpen(limit, value: value)
      return
    }
    guard limit.isWithin(value, limit: bound.value) else {
      let sideText = (limit.isStrict ? "strict " : "") + side.rawValue
      try exceed(
        limit,
        .value(
          value,
          limit: bound.value,
          unit: limit.unit,
          side: side,
          isStrict: limit.isStrict
        ),
        problem:
          "\(bounds) \(value.formatted) is beyond the \(sideText) of \(bound.value.formatted) \(limit.unit)"
      )
      return
    }
    if !bound.beyond.isEmpty {
      let names = bound.beyond.map(\.name).joined(separator: ", ")
      record(limit, .undetermined(value, reason: "Its value is found beyond \(names)"))
    }
  }

  /// A limit's number, nil for a limit that lists values. One an identity gives is evaluated with
  /// the limit's conditions chosen on the axes the selection leaves unset.
  private func bound(of limit: PackageLimit) throws(Refusal) -> Bound? {
    switch limit.value {
      case .number(let number): return Bound(value: number)
      case .identity(let identity):
        let finding = try byLookup.under(limit.unsetConditions(selection)).detached
        let value = try finding.reading(identity).value
        record { trace in
          trace.variablesRead.formUnion(finding.trace.variablesRead)
          trace.variablesRead.formUnion(finding.variablesChecked.value)
        }
        return Bound(
          value: value,
          beyond: finding.exceeded.value,
          axesRead: Set(finding.trace.axesRead.keys)
        )
      case .values: return nil
    }
  }

  /// Checks that the values requested on a limit's axis, at least one, are all among those allowed.
  private func checkSelected(_ limit: PackageLimit, allowed: [String]) throws(Refusal) {
    guard let axis = limit.bounds else { return }
    let chosen = requested[axis] ?? []
    if !chosen.isEmpty, chosen.isSubset(of: allowed) { return }
    let refused = chosen.subtracting(allowed).sorted().joined(separator: ", ")
    try exceed(
      limit,
      .selection(chosen: chosen.sorted(), allowed: allowed),
      problem:
        "\(axis) \(refused.isEmpty ? "unset" : refused) is not among \(allowed.joined(separator: ", "))"
    )
  }

  /// Refuses the calculation as beyond a limit, or under ``LimitPolicy/warn`` records it.
  private func exceed(_ limit: PackageLimit, _ excess: LimitExceedance.Excess, problem: String)
    throws(Refusal)
  {
    guard limitPolicy == .warn else {
      throw Refusal(
        .limit(name: limit.name),
        "\(limit.name): \(problem)\(limit.liftedBy(selection, airframe)) (\(limit.sources.joined(separator: "; ")))"
      )
    }
    record(limit, excess)
  }

  private func record(_ limit: PackageLimit, _ excess: LimitExceedance.Excess) {
    let exceedance = LimitExceedance(
      name: limit.name,
      variable: limit.bounds ?? "",
      excess: excess,
      requires: limit.requires.sorted(),
      excludes: limit.excludes.sorted(),
      sources: limit.sources
    )
    if !exceeded.value.contains(exceedance) { exceeded.value.append(exceedance) }
  }
}

/// A limit's number, and the limits it was itself found beyond.
private struct Bound {
  let value: Double
  var beyond = [LimitExceedance]()

  /// The axes the number was found on the selected values of.
  var axesRead = Set<String>()
}

// MARK: - A runway nothing describes

extension Evaluation {
  /// Whether a limit can't be judged for want of the runway: an open axis, or what lies on the
  /// runway, is among its conditions or tests, or is what it bounds.
  private func dependsOnOpenRunway(_ limit: PackageLimit) -> Bool {
    guard limitPolicy == .warn, !openRunwayAxes.isEmpty else { return false }
    let axes = Set(limit.conditions.keys).union(limit.where.flatMap(\.selectedAxes))
      .union([limit.bounds].compactMap(\.self))
    return !axes.isDisjoint(with: openRunwayAxes) || readsRunwayInput(limit)
      || limit.where.contains(where: readsRunwayInput)
  }

  private func readsRunwayInput(_ limit: PackageLimit) -> Bool {
    limit.bounds.map(Variable.init(rawValue:)).map(RunwayVocabulary.inputs.contains) ?? false
  }

  private func readsRunwayInput(_ test: Test) -> Bool {
    !RunwayVocabulary.inputs.isDisjoint(with: test.variables.map(Variable.init(rawValue:)))
  }

  /// Whether a limit that depends on the runway binds an identity on some runway.
  private func mightBind(_ limit: PackageLimit, _ identity: String) -> Bool {
    guard let bounds = limit.bounds, !unbounded.contains(bounds),
      limit.identities.contains(identity), !(limit.boundsAxis && isSubstituted),
      limit.admits(airframe),
      limit.conditions.allSatisfy({ isMet($1, on: $0) || mightBeMet($1, on: $0) })
    else { return false }
    guard readsRunwayInput(limit) || !limit.ifGiven || givesBounded(limit, bounds: bounds) else {
      return false
    }
    return limit.where.allSatisfy { test in
      isOfRunway(test) || (try? passes([test], pins: [:])) ?? true
    }
  }

  private func isMet(_ value: String, on axis: String) -> Bool {
    selection[axis]?.contains(value) ?? false
  }

  /// Whether an axis might have a value that isn't selected: the runway decides it, or nothing is
  /// selected and the airframe might have it.
  private func mightBeMet(_ value: String, on axis: String) -> Bool {
    if openRunwayAxes.contains(axis) || choices[axis] == nil && isImpliedByOpenRunway(axis) {
      return true
    }
    guard selection[axis] == nil,
      let variation = package.declaredVariations(in: configuration)[axis]
    else { return false }
    let pair = AxisPair(axis: axis, value: value)
    return !variation.isEquipment || package.mightHave(pair, in: configuration, airframe: airframe)
  }

  private func isImpliedByOpenRunway(_ axis: String) -> Bool {
    let variations = package.declaredVariations(in: configuration)
    return openRunwayAxes.contains { name in
      variations[name]?.values.contains { $0.implies[axis] != nil } ?? false
    }
  }

  private func isOfRunway(_ test: Test) -> Bool {
    readsRunwayInput(test) || !openRunwayAxes.isDisjoint(with: test.selectedAxes)
  }

  private func recordOpen(_ limit: PackageLimit, value: Double?) {
    record(limit, .undetermined(value, reason: LimitExceedance.openRunwayReason))
  }
}

extension LimitExceedance {
  /// Why a limit that depends on a runway nothing describes isn't judged.
  static let openRunwayReason =
    "It depends on the runway's surface or condition, which couldn't be told for this aircraft"

  /// Whether the limit wasn't judged for want of the runway's description.
  var isOpenOnRunway: Bool {
    if case .undetermined(_, Self.openRunwayReason) = excess { return true }
    return false
  }
}
