import Foundation

/// Evaluates any identity of an aircraft.
public struct Calculation: Sendable {
  /// The airplane computed for.
  public let aircraft: Aircraft

  /// The values chosen on the package's axes.
  public var choices: Choices

  /// The inputs, those of a segment's end for ``segment(_:from:)``.
  public var inputs: Inputs

  /// Which reader computes the tables.
  public var reader: TableReaderPreference

  /// How tables are read between printed values.
  public var mode: ReadMode

  /// What a figure beyond an operating limit gets.
  public var limits: LimitPolicy

  /// The runway the figures are for, or nil to describe it in ``choices`` and ``inputs``.
  ///
  /// It describes the runway in place of ``choices`` and ``inputs``: no value there on a runway axis
  /// is used, nor any runway condition code, nor a depth unless the resolution is for a condition that
  /// it leaves without one. A segment is on one runway, so none of these is used from its start.
  /// ``Figure/unreadChoices`` and ``Figure/unreadInputs`` list each one that
  /// isn't. Nothing it governs is asked for: a figure that needs more of the runway than it gives is
  /// refused as ``Refusal/Kind/noData``. A figure the condition isn't in says so in
  /// ``Figure/runwayCondition``.
  public var runway: RunwayResolution?

  /// ``Evaluation/shift``. A figure with one doesn't work out its ``Figure/unreadChoices``.
  var shift: EquationShift?

  /// Whether ``uncertainty(of:from:)`` works one out, which takes several more evaluations.
  var findsUncertainty = true

  /// The runway axes whose values nothing tells, on which no operating limit is judged.
  var openRunwayAxes = Set<Axis>()

  private var package: PerformancePackage { aircraft.package }

  /// A calculation from inputs given one by one.
  public init(
    aircraft: Aircraft,
    choices: Choices = [:],
    inputs: Inputs,
    reader: TableReaderPreference = .lookup,
    mode: ReadMode = .interpolate,
    limits: LimitPolicy = .warn,
    runway: RunwayResolution? = nil
  ) {
    self.aircraft = aircraft
    self.choices = choices
    self.inputs = inputs
    self.reader = reader
    self.mode = mode
    self.limits = limits
    self.runway = runway
  }

  /// A calculation with the loadout's choices, and the environment's inputs with the loadout's
  /// winning.
  public init(
    aircraft: Aircraft,
    loadout: Loadout,
    environment: EnvironmentInputs,
    reader: TableReaderPreference = .lookup,
    mode: ReadMode = .interpolate,
    limits: LimitPolicy = .warn,
    runway: RunwayResolution? = nil
  ) {
    self.init(
      aircraft: aircraft,
      choices: loadout.choices,
      inputs: environment.inputs.merging(loadout.inputs),
      reader: reader,
      mode: mode,
      limits: limits,
      runway: runway
    )
  }

  /// Computes an identity. A refusal at any step is the figure's outcome.
  public func evaluate(_ identity: Identity) -> Figure {
    figure(identity, from: nil)
  }

  /// Computes a cumulative identity between two points, such as the time to climb between two
  /// altitudes.
  ///
  /// A cumulative table of a descent runs up from the altitude where the descent ends, so a descent
  /// is a segment from the lower altitude to the higher, as a climb is: ``inputs`` are those at the
  /// top and `start` those at the bottom.
  ///
  /// - Parameters:
  ///   - identity: What to compute.
  ///   - start: The inputs that differ at the segment's start from ``inputs``, which are those at its
  ///     end. They replace them as ``Inputs/merging(_:)`` does.
  public func segment(_ identity: Identity, from start: Inputs) -> Figure {
    figure(identity, from: start)
  }

  /// Computes a range or schedule the manual prints as one result.
  ///
  /// A range needs both of its ends. A schedule's part with no data is nil, and any other refusal of
  /// a part, or no part at all, refuses the schedule.
  public func composite(_ name: Identity) -> CompositeFigure {
    let label = package.composites.first { $0.name == name }?.label ?? name.rawValue
    do throws(Refusal) {
      return CompositeFigure(name: name, label: label, outcome: .success(try parts(of: name)))
    } catch {
      return CompositeFigure(name: name, label: label, outcome: .failure(error))
    }
  }

  private func parts(of name: Identity) throws(Refusal) -> CompositeFigure.Parts {
    let composite = try package.composite(named: name.rawValue)
    let calculation = onRunway
    let settled = calculation.settle(Set(composite.parts.values.map(Identity.init(rawValue:))))
    try calculation.refuseAltogether(try settled.mapError(answerable).get())
    let figures = try PerformancePackage.parts(of: composite) { identity throws(Refusal) in
      let part = calculation.computed(Identity(rawValue: identity), settled: settled, from: nil)
      let figure = accounting(for: part, from: nil)
      if let refusal = figure.refusal { throw refusal }
      return figure
    }
    switch composite.kind {
      case .range:
        guard let low = figures["low"].flatMap(\.self), let high = figures["high"].flatMap(\.self)
        else {
          throw Refusal(.invalidPackage, "\(name) is a range without a low and a high part")
        }
        return .range(low: low, high: high)
      case .schedule:
        return .schedule(
          airspeed: figures["airspeed"].flatMap(\.self),
          mach: figures["mach"].flatMap(\.self)
        )
    }
  }

  /// Refuses what no part of the calculation can do without, such as an airframe the choices aren't
  /// for.
  private func refuseAltogether(_ resolved: ResolvedChoices) throws(Refusal) {
    _ = try evaluation(resolved.choices)
  }

  /// The evaluator's calculation of this one with these choices.
  func evaluation(_ choices: Choices) throws(Refusal) -> Evaluation {
    var evaluation = try package.evaluation(
      inputs: try package.converted(inputs),
      choices: choices.evaluatorChoices,
      configuration: aircraft.configuration.rawValue,
      mode: mode,
      modifiers: true,
      airframe: aircraft.airframe,
      given: [:]
    )
    evaluation.openRunwayAxes = Set(openRunwayAxes.map(\.rawValue))
    return evaluation
  }

  private func figure(_ identity: Identity, from start: Inputs?) -> Figure {
    guard runway != nil, let given = start else {
      return accounting(for: onRunway.computed(identity, from: start), from: start)
    }
    let start = given.removing(RunwayVocabulary.inputs)
    var figure = accounting(for: onRunway.computed(identity, from: start), from: start)
    figure.unreadInputs.formUnion(
      given.variables.subtracting(start.variables).filter { given[$0] != onRunway.inputs[$0] }
    )
    return figure
  }

  /// An identity computed from these choices and inputs as they stand, a segment from the inputs
  /// that differ at its start.
  func computed(_ identity: Identity, from start: Inputs?) -> Computation {
    computed(identity, settled: settle([identity], from: start), from: start)
  }

  private func settle(_ identities: Set<Identity>, from start: Inputs? = nil)
    -> Result<ResolvedChoices, Refusal>
  {
    Result { () throws(Refusal) in
      try aircraft.choices(for: identities, given: choices, reader: reader.onlyReader) {
        ends(aircraft.equipment.merging(choices), from: start)
      }
    }
  }

  /// The evaluator's calculation with these choices at these inputs and, for a segment, at those of
  /// its start; none where the inputs or the choices can't be evaluated.
  func ends(_ choices: Choices, from start: Inputs?) -> [Evaluation] {
    guard let end = try? evaluation(choices) else { return [] }
    guard let start = start.map(inputs.merging) else { return [end] }
    guard let origin = try? package.origin(of: end, inputs: package.converted(start)) else {
      return []
    }
    return [end, origin]
  }

  private func computed(
    _ identity: Identity,
    settled: Result<ResolvedChoices, Refusal>,
    from start: Inputs?
  ) -> Computation {
    let start = start.map(inputs.merging)
    do throws(Refusal) {
      let resolved = try settled.get()
      let depth = assumedDepth(for: identity, resolved.choices, start: start)
      let reading = try assuming(depth)
        .read(identity, resolved, start: start?.assuming(depth: depth))
      let given = inputs.variables.union(start?.variables ?? [])
      let read = Set(reading.trace.variables.map(Variable.init(rawValue:)))
      let figure = Figure(
        identity,
        reading: reading,
        package: package,
        documents: aircraft.documents,
        assumedDepth: isDepthRead(by: reading) ? depth : nil,
        choices: resolved,
        unreadChoices: shift == nil ? unreadChoices(of: identity, reading, start: start) : [:],
        unreadInputs: given.subtracting(read)
      )
      return Computation(figure: figure, trace: reading.trace)
    } catch {
      let resolved = try? settled.get()
      let figure = Figure(
        identity,
        refusal: requiringChoice(error, of: identity, choices: resolved)
          .namingInputVariables(of: package),
        exceeded: limits == .warn ? limitsExceeded(by: identity, resolved, start: start) : [],
        assumedDepth: assumedDepth(where: error, refuses: identity, settled: settled, start: start),
        choices: resolved,
        unreadInputs: inputs.variables.filter { package.variables[$0.rawValue] == nil }
      )
      return Computation(figure: figure, trace: Trace())
    }
  }

  /// The operating limits on an identity that the choices and inputs are beyond whether or not it
  /// has a figure, and those that wait for the runway's description. Any other that can't be judged
  /// is left out, as every one is that needs choices still to be made.
  private func limitsExceeded(
    by identity: Identity,
    _ resolved: ResolvedChoices?,
    start: Inputs?
  ) -> [LimitExceedance] {
    let choices = resolved?.choices ?? aircraft.equipment.merging(choices)
    let depth = assumedDepth(for: identity, choices, start: start)
    var exceeded = [LimitExceedance]()
    for var end in assuming(depth).ends(choices, from: start?.assuming(depth: depth)) {
      end.limitPolicy = .warn
      let found = (try? end.exceedances(of: [identity.rawValue], [:])) ?? []
      exceeded += found.filter { limit in
        let isTold = limit.isOpenOnRunway || resolved != nil && !limit.isUndetermined
        return isTold && !exceeded.contains(limit)
      }
    }
    return exceeded
  }

  /// An identity refused because the runway can't be described to the aircraft, with the operating
  /// limits on it that the choices and inputs are beyond, and those that depend on the runway as
  /// undetermined.
  func refusing(_ identity: Identity, forWantOfRunway refusal: Refusal) -> Figure {
    var calculation = self
    calculation.openRunwayAxes = RunwayVocabulary.axes
    let resolved = try? settle([identity]).get()
    return Figure(
      identity,
      refusal: refusal,
      exceeded: limits == .warn
        ? calculation.limitsExceeded(by: identity, resolved, start: nil) : [],
      choices: nil,
      unreadInputs: []
    )
  }

  /// The depth to compute an identity for where the caller gives neither it nor what it is derived
  /// from, if there is one to assume.
  private func assumedDepth(for identity: Identity, _ choices: Choices, start: Inputs?)
    -> Measurement<Dimension>?
  {
    let given = inputs.variables.union(start?.variables ?? [])
    let ways = [[Variable.depth.rawValue]] + package.alternatives(to: Variable.depth.rawValue)
    let isGiven = ways.contains { given.isSuperset(of: $0.map(Variable.init(rawValue:))) }
    return isGiven ? nil : aircraft.assumedDepth(for: identity, choices)
  }

  private func isDepthRead(by reading: Reading) -> Bool {
    reading.trace.variables.union(reading.variablesChecked).contains(Variable.depth.rawValue)
  }

  /// The depth assumed for a figure that a limit refuses, as the figure warned of the limit has it.
  private func assumedDepth(
    where refusal: Refusal,
    refuses identity: Identity,
    settled: Result<ResolvedChoices, Refusal>,
    start: Inputs?
  ) -> Measurement<Dimension>? {
    guard case .limit = refusal.kind, let choices = try? settled.get().choices,
      assumedDepth(for: identity, choices, start: start) != nil
    else { return nil }
    var warned = self
    warned.limits = .warn
    return warned.computed(identity, settled: settled, from: start).figure.assumedDepth
  }

  /// This calculation with a depth among its inputs, or itself where there is none to add.
  func assuming(_ depth: Measurement<Dimension>?) -> Self {
    var copy = self
    copy.inputs = inputs.assuming(depth: depth)
    return copy
  }

  private func read(_ identity: Identity, _ resolved: ResolvedChoices, start: Inputs?)
    throws(Refusal) -> Reading
  {
    let end = try package.converted(inputs)
    let chosen = resolved.choices.evaluatorChoices
    let configuration = aircraft.configuration.rawValue
    guard let start else {
      return try package.read(
        identity.rawValue,
        inputs: end,
        choices: chosen,
        configuration: configuration,
        mode: mode,
        airframe: aircraft.airframe,
        preference: reader,
        limits: limits,
        shiftedBy: shift,
        openRunwayAxes: Set(openRunwayAxes.map(\.rawValue))
      )
    }
    return try package.readSegment(
      identity.rawValue,
      inputs: end,
      start: try package.converted(start),
      choices: chosen,
      configuration: configuration,
      mode: mode,
      airframe: aircraft.airframe,
      preference: reader,
      limits: limits,
      shiftedBy: shift,
      openRunwayAxes: Set(openRunwayAxes.map(\.rawValue))
    )
  }

  /// A refusal of a figure that depends on an unset axis as the choice it asks for.
  private func requiringChoice(
    _ refusal: Refusal,
    of identity: Identity,
    choices resolved: ResolvedChoices?
  ) -> Refusal {
    guard case .unselected(let axes) = refusal.kind, let axis = axes.first else { return refusal }
    let rule = DefaultRule(
      dataflow: aircraft.dataflow(for: reader.onlyReader),
      equipment: aircraft.equipment,
      requested: [identity]
    )
    let choices = resolved?.choices ?? aircraft.equipment.merging(choices)
    return rule.question(on: axis, choices, reason: refusal.message)?.refusal ?? refusal
  }

  /// The operational axes the caller chose away from their baseline that a figure doesn't depend on:
  /// nothing read them, neither on the axis nor on one its value implies, and nothing changes
  /// without them.
  private func unreadChoices(of identity: Identity, _ reading: Reading, start: Inputs?) -> Choices {
    let untraced = untracedChoices(Set(reading.trace.axesRead.keys))
    var without = self
    without.limits = .warn
    var unread = Choices()
    for (axis, values) in untraced.valuesByAxis.sorted(by: { $0.key < $1.key }) {
      let kept = without.choices
      without.choices = kept.removing([axis])
      if without.gives(reading, for: identity, start: start) {
        unread[all: axis] = values.values
      } else {
        without.choices = kept
      }
    }
    return unread
  }

  /// Whether an identity's figure is the one `reading` gives, computed from the same declarations.
  private func gives(_ reading: Reading, for identity: Identity, start: Inputs?) -> Bool {
    guard let resolved = try? settle([identity], from: start).get() else { return false }
    let depth = assumedDepth(for: identity, resolved.choices, start: start)
    let other = try? assuming(depth).read(identity, resolved, start: start?.assuming(depth: depth))
    return other?.isSameFigure(as: reading) == true
  }

  /// The operational axes the caller chose away from their baseline that no declaration applied in a
  /// figure names, neither the axis nor one its value implies.
  private func untracedChoices(_ axesRead: Set<String>) -> Choices {
    let variations = package.declaredVariations(in: aircraft.configuration.rawValue)
    return Choices(
      choices.valuesByAxis.filter { axis, chosen in
        guard let variation = variations[axis.rawValue], !variation.isEquipment else {
          return false
        }
        guard chosen.values.map(\.rawValue) != variation.baseline.map({ [$0] }) ?? [] else {
          return false
        }
        let reached = Set(implications(of: chosen, on: axis).map(\.axis)).union([axis.rawValue])
        return reached.isDisjoint(with: axesRead)
      }
    )
  }

  /// Everything the values chosen on an axis imply on others.
  func implications(of chosen: ChosenValues, on axis: Axis) -> [AxisPair] {
    let variations = package.declaredVariations(in: aircraft.configuration.rawValue)
    return chosen.values.flatMap { value in
      let pair = AxisPair(axis: axis.rawValue, value: value.rawValue)
      let implied = (try? Selection.implications(variations, of: pair)) ?? [:]
      return implied.map { AxisPair(axis: $0.key, value: $0.value) }
    }
  }
}

/// A figure, with what the evaluator read for it: nothing for a refusal.
struct Computation {
  let figure: Figure
  let trace: Trace
}

extension Inputs {
  /// These inputs with a depth, or as they are where there is none to add.
  fileprivate func assuming(depth: Measurement<Dimension>?) -> Self {
    var copy = self
    if let depth { copy.set(.depth, depth) }
    return copy
  }
}

extension Reading {
  /// Whether another reading gives the same figure from the same declarations, limits aside.
  fileprivate func isSameFigure(as other: Self) -> Bool {
    value == other.value && unit == other.unit && contributions == other.contributions
      && trace.tables == other.trace.tables && trace.contributions == other.trace.contributions
      && trace.axesUnset == other.trace.axesUnset
  }
}
