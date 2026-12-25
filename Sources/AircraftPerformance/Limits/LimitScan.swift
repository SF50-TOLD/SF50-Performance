/// What trying one value of a search found.
protocol SearchTrial {
  var finding: TrialFinding { get }

  /// Every check the value fails, with what it binds.
  var failures: [SearchCheck: SearchBinding] { get }

  /// The checks that can't be made at the value.
  var unchecked: Set<SearchCheck> { get }
}

/// One thing a value is checked against, by the name of the limit or of what it is read from.
struct SearchCheck: Hashable {
  let name: String
}

/// A constraint that binds, and the operating limit or limit weight it is of.
struct SearchBinding: Hashable {
  let constraint: BindingConstraint
  var name: String?
}

/// Whether a value satisfies every constraint.
enum TrialFinding {
  case passes

  /// The value violates a constraint; `hasLengths` says the package gives the lengths to judge it
  /// by.
  case fails(SearchBinding, hasLengths: Bool)

  /// A choice or an input is needed before the value can be judged.
  case asks

  var isPassing: Bool {
    if case .passes = self { return true }
    return false
  }

  var failsWithLengths: Bool {
    if case .fails(_, true) = self { return true }
    return false
  }

  var binding: SearchBinding? {
    if case .fails(let binding, _) = self { return binding }
    return nil
  }
}

/// Finds the highest value of a grid that works, without supposing that a value works where a
/// higher one does.
///
/// A value works where it passes, unless something that can't be checked there fails at a lower
/// value, or at the nearest higher one it can be checked at: a limit whose data ends doesn't end
/// with it. What can't be checked anywhere rules nothing out.
///
/// A coarse pass tries the whole range, and a fine one looks for the highest value that works
/// between the highest coarse one that does and the one above it, or, where no coarse one does,
/// over everything else. Another value that works above the first coarse one, in a gap narrower
/// than a coarse step, can be missed, which only lowers the limit found.
struct LimitScan<Trial: SearchTrial> {
  private static var mostCoarseSteps: Int { 24 }

  /// The values to try, from the lowest.
  let values: [Double]

  private let trial: (Double) -> Trial

  /// The indices of the coarse pass, from the top to the bottom.
  private let coarseIndices: [Int]

  /// The values tried so far, by index.
  private let tried = Box([Int: Trial]())

  init(values: [Double], trial: @escaping (Double) -> Trial) {
    self.values = values
    self.trial = trial
    let top = values.count - 1
    let step = max(1, (top + Self.mostCoarseSteps - 1) / Self.mostCoarseSteps)
    coarseIndices = values.isEmpty ? [] : Array(stride(from: top, to: 0, by: -step)) + [0]
  }

  func run() -> Outcome {
    guard !values.isEmpty else { return .empty }
    if let asking = firstAsking(among: coarseIndices) { return asking }
    guard let working = coarseIndices.first(where: { ruling(on: $0) == nil }) else {
      return searched(values.indices.reversed(), above: nil)
    }
    let next = coarseIndices.last { $0 > working } ?? values.count
    return searched(((working + 1)..<next).reversed(), above: working)
  }

  /// The highest of some values that works, else a coarse one already known to.
  private func searched(
    _ indices: some Sequence<Int>,
    above working: Int?
  ) -> Outcome {
    var limit = working
    for index in indices {
      if let asking = firstAsking(among: [index]) { return asking }
      if ruling(on: index) == nil {
        limit = index
        break
      }
    }
    guard let limit else { return .nothing(blocking()) }
    return .limit(
      values[limit],
      result(at: limit),
      binding: limit + 1 < values.count ? ruling(on: limit + 1) : nil,
      isNonMonotonic: coarseIndices.contains {
        $0 < limit && result(at: $0).finding.failsWithLengths
      }
    )
  }

  private func firstAsking(among indices: [Int]) -> Outcome? {
    for index in indices {
      let found = result(at: index)
      if case .asks = found.finding { return .asked(values[index], found) }
    }
    return nil
  }

  private func result(at index: Int) -> Trial {
    if let known = tried.value[index] { return known }
    let found = trial(values[index])
    tried.value[index] = found
    return found
  }

  /// What keeps a value from working: what it fails, else what can't be checked there and fails
  /// below it or just above it; nil where it works.
  private func ruling(on index: Int) -> SearchBinding? {
    let found = result(at: index)
    if let binding = found.finding.binding { return binding }
    for check in found.unchecked.sorted(by: { $0.name < $1.name }) {
      if let failure = failure(of: check, below: index) ?? failure(of: check, above: index) {
        return failure
      }
    }
    return nil
  }

  /// The failure of a check at a value below one it can't be made at: the highest it can be made
  /// at, or any other tried.
  private func failure(of check: SearchCheck, below index: Int) -> SearchBinding? {
    if let checked = coarseIndices.first(where: { $0 < index && isChecked(check, at: $0) }) {
      for fine in stride(from: index - 1, to: checked, by: -1) where isChecked(check, at: fine) {
        if let failure = result(at: fine).failures[check] { return failure }
        break
      }
    }
    let lower = tried.value.filter { $0.key < index }
    return lower.sorted { $0.key > $1.key }.compactMap { $0.value.failures[check] }.first
  }

  /// The failure of a check at the lowest value above one it can't be made at.
  private func failure(of check: SearchCheck, above index: Int) -> SearchBinding? {
    guard let checked = coarseIndices.last(where: { $0 > index && isChecked(check, at: $0) }),
      let nearest = ((index + 1)...checked).first(where: { isChecked(check, at: $0) })
    else { return nil }
    return result(at: nearest).failures[check]
  }

  private func isChecked(_ check: SearchCheck, at index: Int) -> Bool {
    !result(at: index).unchecked.contains(check)
  }

  /// The failure that says why nothing works: the lowest one that had lengths, since charts that
  /// run out at light weights say nothing about the heavier ones; else the lowest.
  private func blocking() -> Trial {
    let failed = tried.value
      .sorted { $0.key < $1.key }
      .map(\.value)
      .filter { !$0.finding.isPassing }
    guard let blocking = failed.first(where: \.finding.failsWithLengths) ?? failed.first else {
      preconditionFailure("Nothing works, and nothing fails")
    }
    return blocking
  }

  enum Outcome {
    /// There is no value to try.
    case empty

    case asked(Double, Trial)

    /// Nothing works; the trial says why.
    case nothing(Trial)

    /// The highest value that works, and what keeps the one a step above it from working, nil at
    /// the top of the range.
    case limit(Double, Trial, binding: SearchBinding?, isNonMonotonic: Bool)
  }
}
