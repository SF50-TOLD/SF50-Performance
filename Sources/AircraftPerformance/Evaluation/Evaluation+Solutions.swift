/// The value of a user's input at which an identity reaches a target, as a manual reads a chart
/// backwards.
extension Evaluation {
  /// How many times a solution halves the range of its input.
  private static let solvingSteps = 50

  /// The greatest value of a solution's variable, up to its ``ceiling(of:pins:)``, at which its
  /// identity is within its target. The identity is first read at each printed value of the
  /// variable, where it must run in the solution's direction, and the range between the last of them
  /// within the target and the next is then halved until the crossing is known, and interpolated
  /// linearly between the last two values tried.
  func solved(_ solution: Solution, pins: Pins) throws(Refusal) -> QualifiedValue {
    let high = try ceiling(of: solution, pins: pins)
    guard high >= solution.between.0 else {
      throw Refusal(
        .outsideEnvelope(.below),
        "\(solution.owner): \(solution.variable) is limited to \(high.formatted), below the \(solution.between.0.formatted) it is printed from"
      )
    }
    let points = solution.points(upTo: high)
    var trials = [Trial?]()
    for point in points { trials.append(try tried(solution, at: point, pins: pins)) }
    let found = trials.enumerated().compactMap { index, trial in
      trial.map { (index: index, trial: $0) }
    }
    try Self.refuseUnstarted(solution, trials[0])
    try Self.refuseReversals(solution, found.map(\.trial))
    let firstBeyond = found.first { !solution.isWithin($0.trial.margin) }
    if firstBeyond == nil, let top = trials[trials.count - 1] {
      return try solvedAtCeiling(solution, top)
    }
    // The low end has a value, so `found` isn't empty and `beyond` is past it.
    let beyond = firstBeyond?.index ?? found[found.count - 1].index + 1
    if let gap = trials[..<beyond].firstIndex(where: { $0 == nil }) {
      throw Refusal(
        .outsideEnvelope(.within),
        "\(solution.owner): \(solution.identity) has no value at \(solution.variable) \(points[gap].formatted), before it reaches \(found[found.count - 1].trial.sought.value.formatted)"
      )
    }
    return try crossing(
      solution,
      within: found[beyond - 1].trial,
      high: points[beyond],
      beyond: trials[beyond],
      pins: pins
    )
  }

  /// A solution's identity less its target, as its solver reads them, at its range's ends and each
  /// printed value between them, nil where they have no value. A target that is a user's input the
  /// calculation doesn't give is taken as zero, which shifts every one of them alike.
  func margins(of solution: Solution) throws(Refusal) -> [(at: Double, margin: Double?)] {
    let evaluation = withTarget(of: solution)
    guard matches(solution.when, evaluation.selection) else {
      throw Refusal(.noData, "\(solution.name) doesn't apply under \(evaluation.selection.listed)")
    }
    var margins = [(at: Double, margin: Double?)]()
    for point in solution.points(upTo: solution.between.1) {
      margins.append((point, try evaluation.tried(solution, at: point, pins: [:])?.margin))
    }
    return margins
  }

  private func withTarget(of solution: Solution) -> Self {
    let solved = Dictionary(
      ([solution.variable] + solution.binds.keys).map { ($0, 0.0) }
    ) { first, _ in first }
    guard case .identity(let target) = solution.target, !gives(target, pins: solved) else {
      return self
    }
    return restarted(inputs: inputs.merging([target: 0]) { $1 })
  }

  /// The greatest value a solution's variable is solved up to: its range's high end, or for a capped
  /// one the least of that and the maximum limits on it for the identity that apply or might,
  /// whatever the ``LimitPolicy``.
  private func ceiling(of solution: Solution, pins: Pins) throws(Refusal) -> Double {
    guard solution.isCapped else { return solution.between.1 }
    var maximums = [Double]()
    for limit in package.limits[configuration] ?? []
    where limit.caps(solution)
      && package.mightApply(limit, in: configuration, selection: selection, airframe: airframe)
    {
      guard case .number(let maximum) = limit.value, try passes(limit.where, pins: pins) else {
        continue
      }
      record(capping: limit)
      maximums.append(maximum)
    }
    guard let least = maximums.min() else {
      throw Refusal(
        .noData,
        "\(solution.owner): no maximum \(solution.variable) applies in \(configuration) under \(selection.listed)"
      )
    }
    return min(solution.between.1, least)
  }

  /// A solution's trial at one value of its variable, or nil where it has no value, except that a
  /// refusal of the selection at the low end of its range is raised as its own.
  private func tried(_ solution: Solution, at value: Double, pins: Pins) throws(Refusal) -> Trial? {
    do {
      let trial = try trial(solution, at: value, pins: pins)
      return trial.margin.isNaN ? nil : trial
    } catch  where error.isWantOfData && !(error.isDeclared && value == solution.between.0) {
      return nil
    }
  }

  /// A solution's identity and target with its variable at `value` and the inputs it binds at their
  /// identities' values there, interpolated in either mode and without checking a limit. The
  /// identity is read as printed unless the solution has modifiers; the target and the bound
  /// identities, as the calculation reads any.
  private func trial(_ solution: Solution, at value: Double, pins: Pins) throws(Refusal) -> Trial {
    var calculation = interpolating.detached
    calculation.resetCaches()
    var tried = pins.merging([solution.variable: value]) { $1 }
    var bound = [(name: String, reading: QualifiedValue)]()
    for (name, identity) in solution.binds.sorted(by: { $0.key < $1.key }) {
      bound.append((name, try calculation.reading(identity, pins: tried)))
    }
    for (name, reading) in bound { tried[name] = reading.value }
    var reader = calculation.detached
    reader.frames = calculation.frames
    reader.modifiers = solution.modifiers
    reader.resetCaches()
    let marking = detached
    let marks = solution.modifiers ? [] : try marking.marked(solution.identity, pins: tried)
    calculation.record { $0.merge(marking.trace) }
    let read = try reader.reading(solution.identity, pins: tried).joined(marks)
    let sought =
      switch solution.target {
        case .number(let number): QualifiedValue(number)
        case .identity(let name): try calculation.operand(name, pins: tried)
      }
    var readings = calculation.readings.value
    readings.merge(reader.readings.value)
    return Trial(
      at: value,
      read: read,
      sought: sought,
      bound: bound.map(\.reading),
      readings: readings,
      trace: calculation.trace
    )
  }

  /// A solution whose identity stays within its target up to the ceiling: the ceiling, where the
  /// identity reaches the target there or the solution is capped.
  private func solvedAtCeiling(_ solution: Solution, _ trial: Trial) throws(Refusal)
    -> QualifiedValue
  {
    if trial.margin != 0, !solution.isCapped {
      throw Refusal(
        .outsideEnvelope(.above),
        "\(solution.owner): \(solution.identity) reads \(trial.read.value.formatted) at \(solution.variable) \(trial.at.formatted), \(solution.shortfall) \(trial.sought.value.formatted)"
      )
    }
    return try reading(of: solution, at: trial.at, trial: trial)
  }

  /// Where a solution's identity crosses its target between a trial within it and one beyond it, or
  /// without a value, at `high`.
  private func crossing(
    _ solution: Solution,
    within: Trial,
    high: Double,
    beyond: Trial?,
    pins: Pins
  ) throws(Refusal) -> QualifiedValue {
    var (within, high, beyond) = (within, high, beyond)
    for _ in 0..<Self.solvingSteps {
      let middle = (within.at + high) / 2
      let trial = try tried(solution, at: middle, pins: pins)
      if let trial, solution.isWithin(trial.margin) {
        within = trial
      } else {
        (high, beyond) = (middle, trial)
      }
    }
    guard let beyond else {
      throw Refusal(
        .outsideEnvelope(.above),
        "\(solution.owner): \(solution.identity) has no value beyond \(solution.variable) \(within.at.formatted), where it reads \(within.read.value.formatted), \(solution.shortfall) \(within.sought.value.formatted)"
      )
    }
    let step =
      within.margin.isInfinite ? 0 : within.margin / (within.margin - beyond.margin)
    let value = within.at + (high - within.at) * step
    let reached = try tried(solution, at: value, pins: pins) ?? within
    return try reading(of: solution, at: value, trial: reached)
  }

  /// A solved value, with the solution's status and what its operands contribute where a trial read
  /// them: the identity against the solution's direction, the target with it, and each identity an
  /// input is bound to, whose effect can run either way.
  private func reading(of solution: Solution, at value: Double, trial: Trial) throws(Refusal)
    -> QualifiedValue
  {
    readings.value.merge(trial.readings)
    record(solved: solution, value: value, trial: trial.trace)
    return QualifiedValue(value, unit: try package.unit(solution.variable))
      .joined(
        StatusContribution.declared(solution.status, .solution, solution.name),
        trial.read.toward(-solution.sign),
        trial.sought.toward(solution.sign)
      )
      .joined(trial.bound.map(\.eitherWay))
  }
}

extension Evaluation {
  fileprivate static func refuseUnstarted(_ solution: Solution, _ trial: Trial?) throws(Refusal) {
    let low = "\(solution.variable) \(solution.between.0.formatted)"
    guard let trial else {
      throw Refusal(
        .outsideEnvelope(.below),
        "\(solution.owner): \(solution.identity) has no value at \(low)"
      )
    }
    guard solution.isWithin(trial.margin) else {
      let side = solution.direction == .rising ? "above" : "below"
      throw Refusal(
        .outsideEnvelope(.below),
        "\(solution.owner): \(solution.identity) reads \(trial.read.value.formatted), \(side) \(trial.sought.value.formatted), at \(low)"
      )
    }
  }

  /// Refuses a solution whose identity less its target runs against its direction between two
  /// printed values of its variable, so that it may reach the target at several values.
  fileprivate static func refuseReversals(_ solution: Solution, _ trials: [Trial]) throws(Refusal) {
    for (earlier, later) in zip(trials, trials.dropFirst())
    where solution.reverses(from: earlier.margin, to: later.margin) {
      throw Refusal(
        .outsideEnvelope(.within),
        "\(solution.owner): \(solution.identity) isn't monotonic in \(solution.variable) between \(earlier.at.formatted) and \(later.at.formatted)"
      )
    }
  }
}

extension Solution {
  /// What it gives and its name, for messages.
  fileprivate var owner: String { "\(produces) (\(name))" }

  /// How an identity that stops before its target compares with it, for messages.
  fileprivate var shortfall: String { direction == .rising ? "short of" : "above" }
}

/// A solution's identity and target at one value of its variable.
private struct Trial {
  let at: Double
  let read: QualifiedValue
  let sought: QualifiedValue

  /// The identities the inputs the solution binds took their values from.
  let bound: [QualifiedValue]

  let readings: EquationReadings
  let trace: Trace

  /// The identity less the target; not a number where both impose no limit.
  var margin: Double { read.value - sought.value }
}
