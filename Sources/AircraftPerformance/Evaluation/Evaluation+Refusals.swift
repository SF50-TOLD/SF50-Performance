extension Evaluation {
  /// Refuses an identity the configuration's refusals apply to here or in `others`, such as at a
  /// segment's start, reporting one that no choice cures before one of an axis left unset.
  func refuse(_ identity: String, pins: Pins, and others: [Self] = []) throws(Refusal) {
    let (applying, trace) = try traced { () throws(Refusal) in
      var applying = [PackageRefusal]()
      for evaluation in [self] + others {
        applying += try evaluation.refusals(of: identity, pins: pins)
      }
      return applying
    }
    record { $0.merge(trace.ofTests) }
    guard let refusal = applying.first(where: { $0.kind != .unselected }) ?? applying.first else {
      return
    }
    throw refusal.refusal(of: identity)
  }

  /// The refusals that apply to an identity, those with tests only where their tests hold.
  func refusals(of identity: String, pins: Pins) throws(Refusal) -> [PackageRefusal] {
    var applying = [PackageRefusal]()
    for refusal in package.refusals(
      of: identity,
      in: configuration,
      selection: selection,
      requested: requested,
      reader: reader
    ) where try passesIfGiven(refusal.where, pins: pins) {
      applying.append(refusal)
    }
    return applying
  }

  /// Whether every test holds, reading none after the first that doesn't.
  private func passesIfGiven(_ tests: [Test], pins: Pins) throws(Refusal) -> Bool {
    for test in tests where !(try holdsIfGiven(test, pins: pins)) { return false }
    return true
  }

  /// Whether a test holds, a numeric test on a variable the calculation doesn't give not holding.
  private func holdsIfGiven(_ test: Test, pins: Pins) throws(Refusal) -> Bool {
    switch test {
      case .anyOf(let terms):
        for term in terms where try holdsIfGiven(term, pins: pins) { return true }
        return false
      case .selected:
        return try holds(test, pins: pins)
      case .predicate(let variable, _, _):
        guard gives(variable, pins: pins) else { return false }
        return try holds(test, pins: pins)
    }
  }
}
