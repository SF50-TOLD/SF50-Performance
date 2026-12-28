import RealModule

/// How a runway condition is taken where it has no effect to apply.
extension Calculation {
  /// The lengths a runway condition can't be expected to shorten.
  private static let lengths: Set<Identity> = [
    .takeoffGroundRoll, .takeoffDistanceOverObstacle, .takeoffFieldLength, .landingGroundRoll,
    .landingDistanceOverObstacle, .landingFieldLength
  ]

  /// The share of a length by which two computations of one length may differ.
  private static let roundingShare = 1e-9

  /// This calculation on the runway's own values and inputs.
  var onRunway: Self {
    guard let runway else { return self }
    guard runway.condition != nil else { return onDryRunway(runway) }
    var described = described(
      by: runway.picks,
      inputs.removing(runway.governedInputs).merging(runway.inputs)
    )
    if runway.leavesConditionOut { described.openRunwayAxes = [conditionAxis] }
    return described
  }

  /// The axis whose values tell what lies on the runway.
  private var conditionAxis: Axis {
    let axes = aircraft.package.declaredVariations(in: aircraft.configuration.rawValue)
    return axes[Axis.runwayContamination.rawValue] == nil ? .runwaySurface : .runwayContamination
  }

  /// This calculation for the same surface when dry.
  func onDryRunway(_ runway: RunwayResolution) -> Self {
    described(
      by: runway.dryChoices,
      inputs.removing(RunwayVocabulary.inputs).merging(runway.dryInputs)
    )
  }

  private func described(by picks: Choices, _ inputs: Inputs) -> Self {
    var calculation = self
    calculation.runway = nil
    calculation.choices = choices.removing(RunwayVocabulary.axes).merging(picks)
    calculation.inputs = inputs
    return calculation
  }

  /// A figure computed on the runway's condition, warned of where the condition isn't in it, and
  /// replaced by the dry figure where the package gives none for the condition as unsupported, or
  /// gives a shorter length. It lists the caller's description of the runway that the runway's own
  /// took the place of.
  func accounting(for computation: Computation, from start: Inputs?) -> Figure {
    var figure = judgingCodeOnGrass(answerable(computation).figure)
    guard let runway else { return figure }
    guard let condition = runway.condition else {
      var figure = figure
      figure.unreadInputs.subtract(runway.inputs.variables.subtracting(inputs.variables))
      return figure.reporting(overriddenChoices(in: figure), overriddenInputs(by: onRunway))
    }
    guard let value = figure.number else {
      return onRunway.mayFallBack(figure)
        ? fallingBack(figure, runway, condition, from: start) : onCondition(figure)
    }
    let isLength = Self.lengths.contains(figure.identity)
    let isApplied =
      isRead(runway, by: figure, computation.trace) || isLength && runway.dryCoversCondition
    let unread = isApplied ? runway.contaminationUnread(in: computation.trace) : [:]
    if isApplied { figure.assumedRunwayValue = runway.assumed }
    guard !isApplied || isLength else { return onCondition(figure, unread: unread) }
    let dry = answerable(dryComputation(beside: figure, runway, from: start))
    let isDry = dry.figure.number.map { isSame(value, $0) } ?? true
    if !isApplied && isDry {
      return onCondition(
        figure.marked(.runwayConditionNotApplied(condition)),
        unread: runway.conditionChoices
      )
    }
    guard isLength, let dryValue = dry.figure.number else {
      return onCondition(figure, unread: unread)
    }
    if isDry { return onCondition(figure.marked(.runwayConditionUnchanged), unread: unread) }
    guard value < dryValue else { return onCondition(figure, unread: unread) }
    return replacing(
      figure,
      with: dry,
      dryValue,
      .runwayConditionShorterThanDry(conditionValue: value),
      from: start
    )
  }

  private func isSame(_ value: Double, _ other: Double) -> Bool {
    value.isApproximatelyEqual(to: other, relativeTolerance: Self.roundingShare)
  }

  /// Whether a figure read the condition, or a value of the caller's that implies another runway than
  /// the dry one.
  private func isRead(_ runway: RunwayResolution, by figure: Figure, _ trace: Trace) -> Bool {
    runway.isRead(in: trace)
      || axesImplyingCondition(runway, in: figure).contains { trace.axesRead[$0.rawValue] != nil }
  }

  /// The dry figure with its warning, else the question it asks, else the condition's refusal.
  private func fallingBack(
    _ figure: Figure,
    _ runway: RunwayResolution,
    _ condition: Contamination,
    from start: Inputs?
  ) -> Figure {
    let dry = answerable(dryComputation(beside: figure, runway, from: start))
    if let value = dry.figure.number {
      return replacing(figure, with: dry, value, .runwayConditionNotApplied(condition), from: start)
    }
    if case .choiceRequired(let axis, _) = dry.figure.refusal?.kind,
      choices.valuesByAxis[axis] == nil
    {
      return onDry(dry.figure)
    }
    return onCondition(figure)
  }

  /// The dry figure in place of the condition's, with the limits in force on the condition, or where
  /// limits refuse, the refusal of one.
  private func replacing(
    _ figure: Figure,
    with dry: Computation,
    _ value: Double,
    _ warning: Figure.RunwayConditionWarning,
    from start: Inputs?
  ) -> Figure {
    do throws(Refusal) {
      let found = try exceedances(replacing: figure, with: dry, value, from: start)
      // A limit on the identity's own result is judged on the value shown.
      let others = figure.exceeded.filter { $0.variable != figure.identity.rawValue }
      var replacement = dry.figure.marked(warning).exceeding(others).exceeding(found)
      replacement.assumedDepth = figure.assumedDepth
      replacement.assumedRunwayValue = figure.assumedRunwayValue
      return onDry(replacement)
    } catch {
      return onCondition(figure.refused(by: error))
    }
  }

  /// The limits in force on the runway's condition for the dry figure in place of the condition's:
  /// its value, what it was computed from, and the values it was computed with.
  private func exceedances(
    replacing figure: Figure,
    with dry: Computation,
    _ value: Double,
    from start: Inputs?
  ) throws(Refusal) -> [LimitExceedance] {
    guard let settled = figure.choices?.choices else { return [] }
    let identity = figure.identity.rawValue
    let condition = onRunway.assuming(figure.assumedDepth)
    let choices = [settled.merging(choicesMade(by: dry.figure, unlike: figure)), settled]
    let evaluations = choices.lazy.map { condition.ends($0, from: start) }.first { !$0.isEmpty }
    var found = [LimitExceedance]()
    for var end in evaluations ?? [] {
      end.limitPolicy = limits
      found += try end.exceedances(
        of: dry.trace.identitiesBounded.union([identity]),
        [identity: value]
      )
    }
    return found
  }
}

// MARK: - The caller's description of the runway

extension Calculation {
  /// A figure on the runway's condition with what of the runway's description isn't in it.
  private func onCondition(_ figure: Figure, unread: Choices = [:]) -> Figure {
    figure.reporting(
      unread.merging(overriddenChoices(in: figure)),
      overriddenInputs(by: onRunway)
    )
  }

  /// A dry figure in place of the condition's, with what of the runway's description isn't in it.
  private func onDry(_ figure: Figure) -> Figure {
    guard let runway else { return figure }
    var figure = figure
    figure.unreadInputs.formIntersection(inputs.variables.union(runway.inputs.variables))
    return figure.reporting(
      runway.conditionChoices.merging(overriddenChoices(in: figure)),
      overriddenInputs(by: onDryRunway(runway))
    )
  }

  /// The caller's values that a figure wasn't computed with: those on the runway axes, and in a dry
  /// figure those that imply another runway.
  private func overriddenChoices(in figure: Figure) -> Choices {
    guard let used = figure.choices?.selection else {
      return Choices(
        choices.valuesByAxis.filter { axis, value in
          RunwayVocabulary.axes.contains(axis) && runway?.picks.valuesByAxis[axis] != value
        }
      )
    }
    return Choices(choices.valuesByAxis.filter { used.valuesByAxis[$0.key] != $0.value })
  }

  /// The inputs, the caller's or the runway's, that a calculation has another value for or none.
  private func overriddenInputs(by calculation: Self) -> Set<Variable> {
    [inputs, runway?.inputs ?? Inputs()].reduce(into: []) { overridden, given in
      overridden.formUnion(given.variables.filter { given[$0] != calculation.inputs[$0] })
    }
  }
}

// MARK: - What the runway leaves out

extension Calculation {
  private func answerable(_ computation: Computation) -> Computation {
    guard let refusal = computation.figure.refusal else { return computation }
    return Computation(
      figure: computation.figure.refused(by: answerable(refusal)),
      trace: computation.trace
    )
  }

  /// A refusal that wants a value or an input only the runway may give as one for want of data: the
  /// caller's wouldn't be used.
  func answerable(_ refusal: Refusal) -> Refusal {
    guard let runway, let wanted = runway.wanted(by: refusal) else { return refusal }
    return Refusal(
      .noData,
      "\(aircraft.title) has no data for this runway, whose condition gives no \(wanted) to read it by"
    )
  }
}

// MARK: - Falling back

extension Calculation {
  /// Whether a refused figure is one the package declares unsupported for the runway's condition
  /// alone, and no limit on a selection forbids the runway.
  private func mayFallBack(_ figure: Figure) -> Bool {
    guard figure.refusal?.kind == .unsupportedSelection, let resolved = figure.choices,
      var evaluation = try? evaluation(resolved.choices)
    else { return false }
    // The tables' reader is the last to refuse, unless only the equations' may give the figure.
    evaluation.reader = reader.onlyReader ?? .lookup
    let identity = figure.identity.rawValue
    guard let refusals = try? evaluation.refusals(of: identity, pins: [:]) else { return false }
    return !refusals.isEmpty && refusals.allSatisfy(isOfRunwayAlone)
      && !isForbidden(identity, evaluation)
  }

  private func isOfRunwayAlone(_ refusal: PackageRefusal) -> Bool {
    refusal.kind == .unsupported && refusal.several.isEmpty && refusal.where.isEmpty
      && refusal.conditions.keys.allSatisfy {
        RunwayVocabulary.axes.contains(Axis(rawValue: $0))
      }
  }

  private func isForbidden(_ identity: String, _ evaluation: Evaluation) -> Bool {
    let configuration = aircraft.configuration.rawValue
    return (aircraft.package.limits[configuration] ?? []).contains { limit in
      guard case .values(let allowed) = limit.value, let axis = limit.bounds,
        RunwayVocabulary.axes.contains(Axis(rawValue: axis)), limit.identities.contains(identity),
        let chosen = evaluation.selection[axis]
      else { return false }
      return !chosen.isSubset(of: allowed)
        && aircraft.package.mightApply(
          limit,
          in: configuration,
          selection: evaluation.selection,
          airframe: aircraft.airframe
        )
    }
  }
}

extension RunwayResolution {
  /// The inputs taken from the runway alone. A condition reported without a depth leaves that to the
  /// caller.
  fileprivate var governedInputs: Set<Variable> {
    condition == nil ? RunwayVocabulary.inputs : inputs.variables.union([.rwycc])
  }

  /// The runway axis or input a refusal asks for that only the runway may give, if it asks for one.
  fileprivate func wanted(by refusal: Refusal) -> String? {
    if case .choiceRequired(let axis, _) = refusal.kind, RunwayVocabulary.axes.contains(axis) {
      return axis.rawValue
    }
    return refusal.missingInput.flatMap {
      governedInputs.contains(Variable(rawValue: $0)) ? $0 : nil
    }
  }

  /// Whether a computation read the condition: its depth or its code, or a value that sets it apart
  /// from the dry runway.
  fileprivate func isRead(in trace: Trace) -> Bool {
    let described = conditionChoices.valuesByAxis
    let told = described.isEmpty ? inputs.variables : inputs.variables.union([.depth])
    return told.contains { trace.variablesRead.contains($0.rawValue) }
      || described.contains { isRead($0.value, on: $0.key, in: trace) }
  }

  /// The contaminant, where a computation that read the condition read no value for it.
  fileprivate func contaminationUnread(in trace: Trace) -> Choices {
    Choices(
      conditionChoices.valuesByAxis.filter { axis, chosen in
        axis == .runwayContamination && !isRead(chosen, on: axis, in: trace)
      }
    )
  }

  private func isRead(_ chosen: ChosenValues, on axis: Axis, in trace: Trace) -> Bool {
    trace.axesRead[axis.rawValue]?.isDisjoint(with: chosen.values.map(\.rawValue)) == false
  }
}

extension Figure {
  /// This figure with more of the caller's choices and inputs that nothing in it depends on.
  fileprivate func reporting(_ choices: Choices, _ inputs: Set<Variable>) -> Self {
    var figure = self
    figure.unreadChoices = unreadChoices.merging(choices)
    figure.unreadInputs.formUnion(inputs)
    return figure
  }

  /// This figure with the limits another calculation of it was found beyond. One undetermined in
  /// both is listed once, for the other's reason.
  func exceeding(_ others: [LimitExceedance]) -> Self {
    var figure = self
    figure.exceeded.removeAll { own in others.contains { $0.isSameLimit(undetermined: own) } }
    for exceedance in others where !figure.exceeded.contains(exceedance) {
      figure.exceeded.append(exceedance)
    }
    return figure
  }

  /// This figure without its value, with the operating limits it is beyond.
  func refused(by refusal: Refusal) -> Self {
    Figure(
      identity,
      refusal: refusal,
      exceeded: exceeded,
      assumedDepth: assumedDepth,
      choices: choices,
      unreadInputs: unreadInputs
    )
  }
}

extension LimitExceedance {
  /// Whether the runway's surface or condition isn't among the values the limit allows.
  var isOfRunwaySelection: Bool {
    guard case .selection = excess else { return false }
    return RunwayVocabulary.axes.contains(Axis(rawValue: variable))
  }

  /// Whether the limit couldn't be judged.
  var isUndetermined: Bool {
    if case .undetermined = excess { return true }
    return false
  }

  /// Whether this and another are one limit, neither of them determined.
  fileprivate func isSameLimit(undetermined other: Self) -> Bool {
    isUndetermined && other.isUndetermined && name == other.name && variable == other.variable
      && requires == other.requires && excludes == other.excludes && sources == other.sources
  }
}
