/// A figure, how far it can be relied on, and how its tables were read.
struct Reading: Sendable, Hashable {
  /// The figure.
  let value: Double

  /// The figure's unit, or nil where the package declares none for it.
  let unit: String?

  /// Every status other than ``DataStatus/approved`` of what the figure was computed from, and what
  /// gave each.
  let contributions: Set<StatusContribution>

  /// The reader that computed it.
  let reader: TableReader

  /// The tables read by equation, by table key.
  let equations: [String: EquationReading]

  /// A shift of each equation read, a segment's at each of its ends.
  let equationShifts: [EquationShift]

  /// The tables read that take inputs and name no equation, where the reader was the equations'.
  let uncovered: Set<String>

  /// The corrections applied beyond the limits they are published for, by modifier name and the side
  /// of those limits the input lies on.
  let extrapolatedCorrections: [String: Refusal.Side]

  /// The corrections whose input lies beyond their limits on the side that improves performance, and
  /// which were applied at the limit instead, by modifier name and side.
  let clampedCorrections: [String: Refusal.Side]

  /// The operating limits the figure was computed beyond, or couldn't be checked against, under
  /// ``LimitPolicy/warn``.
  let exceeded: [LimitExceedance]

  /// The variables those limits were checked with, whether or not the figure is beyond them.
  let variablesChecked: Set<String>

  /// What the figure was computed from.
  let trace: Trace

  /// How far the figure can be relied on, with ``DataStatus/approximate`` in place of an upper and a
  /// lower bound together. Empty for an approved figure.
  var statuses: Set<DataStatus> { contributions.statuses }

  fileprivate init(_ result: QualifiedValue, of evaluation: Evaluation, from origin: Evaluation?) {
    let ended = evaluation.readings.value
    let started = origin?.readings.value ?? EquationReadings()
    var readings = ended
    readings.merge(started)
    readings.equations = ended.equations.merging(started.equations) { $1.joined(with: $0) }
    value = result.value
    unit = result.unit
    contributions = result.contributions
    reader = readings.equations.isEmpty ? .lookup : .equation
    equations = readings.equations
    uncovered = readings.uncovered
    equationShifts = ended.shifts(atStart: false) + started.shifts(atStart: true)
    extrapolatedCorrections = readings.corrections
    clampedCorrections = readings.clampedCorrections
    exceeded = evaluation.exceeded.value
    variablesChecked = evaluation.variablesChecked.value
    trace = evaluation.trace
  }
}

extension PerformancePackage {
  private static func refuseUncovered(
    _ identity: String,
    _ reading: Reading
  ) throws(Refusal) {
    if !reading.uncovered.isEmpty {
      throw Refusal(
        .noData,
        "\(identity) reads \(reading.uncovered.sorted().joined(separator: ", ")), which name no equation"
      )
    }
    if reading.equations.isEmpty {
      throw Refusal(.noData, "\(identity) reads no table that names an equation")
    }
  }

  /// Computes an identity, with its unit, statuses, reader details and exceeded limits.
  ///
  /// A table read by its equation is evaluated at the inputs as given, not held as its lookup holds
  /// them; in ``ReadMode/grid``, an input within its printed values is read at the more
  /// conservative printed value, as the lookup reads it. Beyond its printed values the equation is
  /// extrapolated up to the bounds the table declares, which hold for its inputs together. On a
  /// side the table declares none for, it stops where the equation clearly stops describing the
  /// table: where its sign differs from every printed value, or where it turns against the
  /// direction the table runs in at its edge, followed step by step along each such input alone and
  /// then along each as it joins the inputs beyond the table before it, those with a bound first
  /// and then those on the side that worsens performance. On the side of an input that improves
  /// performance, the equation is read at that point or bound instead, or at the table's edge where
  /// the input's joining the others turns it; on the side that worsens it, or for an input with no
  /// worse side, the figure is refused. A correction that scales with its input is likewise applied
  /// beyond the limits it is published for on the side that worsens performance, and at its limit
  /// on the side that improves it; one published only at a value, as a fixed amount over a range,
  /// or for an input with no worse side, is not. Nor is one to a figure read from a cruise or
  /// descent table, for which a variable's own worse side may not hold: beyond its limits on either
  /// side the figure is refused. A figure read by equation where the cells give none is
  /// ``DataStatus/estimated``. Limits are checked by lookup, whatever the reader.
  ///
  /// - Parameters:
  ///   - preference: The reader to use.
  ///   - limits: Whether a figure beyond an operating limit is refused or given with the limit
  ///     recorded.
  ///   - The other parameters are those of ``evaluate(_:inputs:choices:configuration:mode:modifiers:airframe:given:)``.
  /// - Throws: A ``Refusal`` naming why the package gives no figure, or, for
  ///   ``TableReaderPreference/equationOnly``, why it gives none by equation.
  func read(
    _ identity: String,
    inputs: [String: Double],
    choices: [String: VariationChoice] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    airframe: Airframe = Airframe(),
    given: [String: Double] = [:],
    preference: TableReaderPreference,
    limits: LimitPolicy = .warn,
    shiftedBy shift: EquationShift? = nil,
    openRunwayAxes: Set<String> = []
  ) throws(Refusal) -> Reading {
    try reading(identity, preference: preference) { reader throws(Refusal) in
      var evaluation = try evaluation(
        inputs: inputs,
        choices: choices,
        configuration: configuration,
        mode: mode,
        modifiers: modifiers,
        airframe: airframe,
        given: given,
        reader: reader,
        limits: limits
      )
      evaluation.shift = shift
      evaluation.openRunwayAxes = openRunwayAxes
      return Reading(try evaluation.reading(identity), of: evaluation, from: nil)
    }
  }

  /// Computes a cumulative identity between two points, such as the time to climb between two
  /// altitudes, with its unit, statuses, reader details and exceeded limits.
  ///
  /// - Parameters:
  ///   - inputs: The inputs at the segment's end, the higher altitude of a climb or a descent.
  ///   - start: Every input at the segment's start, including those it shares with the end. Unlike
  ///     the end's, they aren't refused for giving the wind both ways or a headwind and a tailwind.
  ///   - The other parameters are those of ``read(_:inputs:choices:configuration:mode:modifiers:airframe:given:preference:limits:)``.
  /// - Throws: As ``read(_:inputs:choices:configuration:mode:modifiers:airframe:given:preference:limits:)``.
  func readSegment(
    _ identity: String,
    inputs: [String: Double],
    start: [String: Double],
    choices: [String: VariationChoice] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    airframe: Airframe = Airframe(),
    given: [String: Double] = [:],
    preference: TableReaderPreference,
    limits: LimitPolicy = .warn,
    shiftedBy shift: EquationShift? = nil,
    openRunwayAxes: Set<String> = []
  ) throws(Refusal) -> Reading {
    try reading(identity, preference: preference) { reader throws(Refusal) in
      var end = try evaluation(
        inputs: inputs,
        choices: choices,
        configuration: configuration,
        mode: mode,
        modifiers: modifiers,
        airframe: airframe,
        given: given,
        reader: reader,
        limits: limits
      )
      end.openRunwayAxes = openRunwayAxes
      var origin = try origin(of: end, inputs: start)
      origin.readings = Box(EquationReadings())
      if shift?.isAtStart == true { origin.shift = shift } else { end.shift = shift }
      return Reading(try end.segment(identity, origin: origin), of: end, from: origin)
    }
  }

  /// What `read` gives by lookup where equations were refused. Where that is refused for want of data
  /// too, an input outside what the equations describe is why.
  private func byLookup(
    insteadOf refusal: Refusal,
    read: (TableReader) throws(Refusal) -> Reading
  ) throws(Refusal) -> Reading {
    do {
      return try read(.lookup)
    } catch let error where error.isWantOfData && refusal.kind.isOutsideEnvelope {
      throw refusal
    }
  }

  /// What `read` gives with the reader `preference` calls for.
  private func reading(
    _ identity: String,
    preference: TableReaderPreference,
    read: (TableReader) throws(Refusal) -> Reading
  ) throws(Refusal) -> Reading {
    guard preference != .lookup else { return try read(.lookup) }
    let byEquation: Reading
    do {
      byEquation = try read(.equation)
    } catch let error where preference == .preferEquation && error.isWantOfData {
      return try byLookup(insteadOf: error, read: read)
    }
    if preference == .equationOnly {
      try Self.refuseUncovered(identity, byEquation)
    } else if byEquation.reader == .lookup {
      return try read(.lookup)
    }
    return byEquation
  }
}
