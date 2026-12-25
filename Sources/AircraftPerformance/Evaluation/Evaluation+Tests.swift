extension Evaluation {
  /// Whether every test holds; every numeric test in an any-of group is evaluated.
  func passes(_ tests: [Test], pins: Pins) throws(Refusal) -> Bool {
    var all = true
    for test in tests where !(try holds(test, pins: pins)) { all = false }
    return all
  }

  func holds(_ test: Test, pins: Pins) throws(Refusal) -> Bool {
    switch test {
      case .anyOf(let terms):
        var any = false
        for term in terms where try holds(term, pins: pins) { any = true }
        return any
      case let .selected(axis, value):
        return selection.holds(value, on: axis)
      case let .predicate(variable, comparison, value):
        return comparison.holds(try self.variable(variable, pins: pins), value)
    }
  }
}
