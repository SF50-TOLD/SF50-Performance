import Foundation
import Synchronization

/// Which reader computes a figure's tables.
public enum TableReaderPreference: Sendable, Hashable {
  /// Interpolate every table's printed cells.
  case lookup

  /// Read each table that names an equation by it, and the rest by lookup; read the figure by lookup
  /// when it reads no equation, or when it is refused for want of data.
  case preferEquation

  /// Read each table that names an equation by it, refusing a figure that reads a table naming none.
  case equationOnly
}

/// The reader that computed a figure's tables.
public enum TableReader: Sendable, Hashable {
  /// Every table was read by interpolating its printed cells.
  case lookup

  /// At least one table was read by its equation.
  case equation
}

/// A figure and how its tables were read.
public struct Reading: Sendable, Hashable {
  /// The figure, in the unit its table declares.
  public let value: Double

  /// The reader that computed it.
  public let reader: TableReader

  /// The tables read by equation, by table key.
  public let equations: [String: EquationReading]

  /// The corrections applied beyond the limits they are published for, by modifier name and the side
  /// of those limits the input lies on.
  public let extrapolatedCorrections: [String: Refusal.Side]

  /// The corrections whose input lies beyond their limits on the side that improves performance, and
  /// which were applied at the limit instead, by modifier name and side.
  public let clampedCorrections: [String: Refusal.Side]

  /// The operating limits the figure was computed beyond, under ``LimitPolicy/warn``.
  public let exceeded: [LimitExceedance]
}

/// One table read by its equation.
public struct EquationReading: Sendable, Hashable {
  /// The equation's name.
  public let equation: String

  /// The equation's typical error where it was read, as a root-mean-square.
  public let rmse: Double

  /// Each input beyond the table's printed values, by the side it lies on: the equation was
  /// extrapolated along it.
  public let extrapolated: [String: Refusal.Side]

  /// Each input the equation was read short of, by the side it lies on. Beyond the bound the table
  /// declares, or beyond where the equation stops describing the table, on the side of the input that
  /// improves performance, the equation is read at that point instead, so the figure is conservative.
  public let clamped: [String: Refusal.Side]

  /// Whether the inputs lie within the printed values but on a cell the table leaves blank.
  public let atBlankCell: Bool

  /// Whether the equation was read where the table prints nothing.
  public var isOutsideData: Bool { atBlankCell || !extrapolated.isEmpty }
}

/// What an evaluation read by equation, and the tables in its dataflow that name no equation.
struct EquationReadings {
  var equations = [String: EquationReading]()
  var uncovered = Set<String>()
  var corrections = [String: Refusal.Side]()
  var clampedCorrections = [String: Refusal.Side]()
}

extension PerformancePackage {
  private static func refuseUncovered(
    _ identity: String,
    _ readings: EquationReadings
  ) throws(Refusal) {
    if !readings.uncovered.isEmpty {
      throw Refusal(
        .noData,
        "\(identity) reads \(readings.uncovered.sorted().joined(separator: ", ")), which name no equation"
      )
    }
    if readings.equations.isEmpty {
      throw Refusal(.noData, "\(identity) reads no table that names an equation")
    }
  }

  /// Computes an identity, reading its tables as `preference` says.
  ///
  /// A table read by its equation is evaluated at the inputs as given, not held as its lookup holds
  /// them; in ``ReadMode/grid``, an input within its printed values is read at the more conservative
  /// printed value, as the lookup reads it. Beyond its printed values the equation is extrapolated up
  /// to the bounds the table declares. It stops where the equation clearly stops describing the
  /// table: where its sign differs from every printed value, or where it turns against the direction
  /// the table runs in at its edge, followed step by step along each input alone and then along each
  /// as it joins the inputs beyond the table before it, those on the side that worsens performance
  /// first. On the side of an input that improves performance, the equation is read at that point or
  /// bound instead, or at the table's edge where the input's joining the others turns it; on the side
  /// that worsens it, or for an input with no worse side, the figure is refused. A correction that
  /// scales with its input is likewise applied beyond the limits it is published for on the side that
  /// worsens performance, and at its limit on the side that improves it; one published only at a
  /// value, as a fixed amount over a range, or for an input with no worse side, is not. Limits are
  /// checked by lookup, whatever the reader.
  ///
  /// - Parameters:
  ///   - preference: The reader to use.
  ///   - limits: Whether a figure beyond an operating limit is refused or given with the limit
  ///     recorded. Either way, a figure that ``TableReaderPreference/lookup`` or
  ///     ``TableReaderPreference/preferEquation`` can't give for want of data beyond a limit is
  ///     refused for the limit, and ``TableReaderPreference/equationOnly`` refuses it with the reason
  ///     it gives none by equation.
  ///   - The other parameters are those of ``evaluate(_:inputs:choices:configuration:mode:modifiers:embodied:given:)``.
  /// - Throws: A ``Refusal`` naming why the package gives no figure, or, for
  ///   ``TableReaderPreference/equationOnly``, why it gives none by equation.
  public func read(
    _ identity: String,
    inputs: [String: Double],
    choices: [String: String] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    embodied: Set<String>? = nil,
    given: [String: Double] = [:],
    preference: TableReaderPreference,
    limits: LimitPolicy = .warn
  ) throws(Refusal) -> Reading {
    func evaluation(_ reader: TableReader) throws(Refusal) -> Evaluation {
      try self.evaluation(
        inputs: inputs,
        choices: choices,
        configuration: configuration,
        mode: mode,
        modifiers: modifiers,
        embodied: embodied,
        given: given,
        reader: reader,
        limits: limits
      )
    }
    func byLookup() throws(Refusal) -> Reading {
      let byLookup = try evaluation(.lookup)
      let value: Double
      do {
        value = try byLookup.value(identity)
      } catch {
        throw byLookup.refusal(replacing: error)
      }
      return Reading(
        value: value,
        reader: .lookup,
        equations: [:],
        extrapolatedCorrections: [:],
        clampedCorrections: [:],
        exceeded: byLookup.exceeded.value.map(\.limit)
      )
    }
    guard preference != .lookup else { return try byLookup() }
    let byEquation = try evaluation(.equation)
    let value: Double
    do {
      value = try byEquation.value(identity)
    } catch let error where preference == .preferEquation && error.isWantOfData {
      return try byLookup()
    }
    let readings = byEquation.readings.value
    if preference == .equationOnly {
      try Self.refuseUncovered(identity, readings)
    } else if readings.equations.isEmpty {
      return try byLookup()
    }
    return Reading(
      value: value,
      reader: .equation,
      equations: readings.equations,
      extrapolatedCorrections: readings.corrections,
      clampedCorrections: readings.clampedCorrections,
      exceeded: byEquation.exceeded.value.map(\.limit)
    )
  }

  /// A configuration's equation, read when first used.
  func equation(_ name: String, configuration: String) throws(Refusal) -> PackageEquation {
    let key = "\(configuration)/\(name)"
    return try loadedEquations.withLock {
      (equations: inout [String: PackageEquation]) throws(Refusal) -> PackageEquation in
      if let equation = equations[key] { return equation }
      let url =
        root
        .appending(path: configuration)
        .appending(path: "regressions")
        .appending(path: "\(name).json")
      let equation = try PackageEquation(url: url)
      equations[key] = equation
      return equation
    }
  }

  /// A table's entry in `residuals.json`, which is read when first used.
  func residual(_ table: PackageTable) throws(Refusal) -> Residual {
    let residuals = try loadedResiduals.withLock {
      (residuals: inout [String: Residual]?) throws(Refusal) -> [String: Residual] in
      if let residuals { return residuals }
      let url = root.appending(path: "residuals.json")
      let loaded: [String: Residual]
      do {
        loaded = try JSONDecoder().decode([String: Residual].self, from: Data(contentsOf: url))
      } catch {
        throw Refusal(.invalidPackage, "residuals.json can't be read: \(error)")
      }
      residuals = loaded
      return loaded
    }
    guard let residual = residuals[table.residualKey] else {
      throw Refusal(.invalidPackage, "residuals.json has no \(table.residualKey)")
    }
    return residual
  }
}

extension Evaluation {
  /// How many steps an extrapolation's trend and sign are checked at over each printed span of its
  /// input.
  private static let stepsPerSpan = 16.0

  /// The most steps an extrapolation is checked at, however far it reaches.
  private static let maximumSteps = 4096.0

  /// How much two values may differ by floating-point noise alone, relative to their size.
  private static let relativeEpsilon = 1e-9

  /// This calculation with every table read by lookup, as limits are checked.
  var byLookup: Self {
    guard reader != .lookup else { return self }
    var copy = self
    copy.reader = .lookup
    return copy
  }

  /// The side of the printed values each input lies on where `point` lies beyond `edge`.
  private static func sides(of point: [Double], beyond edge: [Double]) -> [Int: Refusal.Side] {
    zip(point, edge).enumerated().reduce(into: [:]) { sides, element in
      let (index, (x, printed)) = element
      if x < printed { sides[index] = .below } else if x > printed { sides[index] = .above }
    }
  }

  private static func isBlank(_ table: PackageTable, at point: [Double]) -> Bool {
    do {
      _ = try table.lookup(point, mode: .interpolate)
      return false
    } catch {
      return error.kind == .outsideEnvelope(.within)
    }
  }

  private static func value(
    of equation: PackageEquation,
    table: PackageTable,
    at point: [Double]
  ) throws(Refusal) -> Double {
    let inputs = Dictionary(uniqueKeysWithValues: zip(table.inputs, point))
    var values = [String: Double]()
    for variable in equation.variables {
      guard let value = inputs[variable] else {
        throw Refusal(
          .invalidPackage,
          "\(equation.name) takes \(variable), which \(table.key) doesn't take"
        )
      }
      values[variable] = value
    }
    let result = try equation.value(values)
    guard result.isFinite else {
      throw Refusal(
        .outsideEnvelope(.within),
        "\(equation.name) has no value at \(PackageTable.cellText(table.inputs, point))"
      )
    }
    return result
  }

  /// Refuses an extrapolated value whose sign differs from that of every printed value.
  private static func guardSign(
    _ value: Double,
    table: PackageTable,
    side: Refusal.Side
  ) throws(Refusal) {
    guard !table.isBoolean else { return }
    let sign = try table.printedSign()
    guard sign != 0, value * sign <= 0 else { return }
    throw Refusal(
      .outsideEnvelope(side),
      "\(table.equation ?? table.key) gives \(value.formatted) beyond the printed data of \(table.key), whose every value is \(sign > 0 ? "above" : "below") zero"
    )
  }

  /// Whether an input beyond its table on `side` is read short of its value rather than refused.
  private static func isClamped(_ table: PackageTable, input index: Int, side: Refusal.Side) -> Bool
  {
    Vocabulary.worsens(table.inputs[index], toward: side) == false
  }

  /// The bound the table declares that `x` lies beyond on `side`, which the input is read at; refuses
  /// unless the input improves performance there.
  private static func bound(
    _ table: PackageTable,
    input index: Int,
    side: Refusal.Side,
    beyond x: Double
  ) throws(Refusal) -> Double? {
    guard let bound = table.extrapolationBound(input: index, side: side),
      side == .below ? x < bound : x > bound
    else { return nil }
    guard isClamped(table, input: index, side: side) else {
      throw Refusal(
        .outsideEnvelope(side),
        "\(table.key) describes nothing at \(table.inputs[index]) \(x.formatted), beyond \(bound.formatted)"
      )
    }
    return bound
  }

  /// The furthest value of one input, from its value at the table's edge in `start` toward
  /// `target`, up to which the equation keeps the sign of every printed value and the direction the
  /// table runs in along it at `edge`, or `nil` when it keeps both all the way. Refuses instead,
  /// saying `why`, unless the input improves performance there.
  ///
  /// The equation is checked at steps of a fixed share of the input's printed span, so where it stops
  /// doesn't depend on how far beyond it the input lies.
  private static func sensibleExtent(
    _ equation: PackageEquation,
    table: PackageTable,
    input index: Int,
    side: Refusal.Side,
    edge: [Double],
    from start: [Double],
    to target: Double,
    why: () -> String
  ) throws(Refusal) -> Double? {
    let from = start[index]
    let span = try table.printedSpan(index)
    let distance = abs(target - from)
    let step = max(span / stepsPerSpan, distance / maximumSteps) * (target > from ? 1 : -1)
    let sign = table.isBoolean ? 0 : try table.printedSign()
    var direction = try printedDirection(table, input: index, side: side, edge: edge)
    var sample = start
    var previous = try value(of: equation, table: table, at: sample)
    while sample[index] != target {
      let reached = sample[index]
      let next = reached + step
      sample[index] = next != reached && abs(next - from) < distance ? next : target
      let current = try value(of: equation, table: table, at: sample)
      defer { previous = current }
      guard turns(from: previous, to: current, sign: sign, direction: &direction) else { continue }
      guard isClamped(table, input: index, side: side) else {
        throw Refusal(.outsideEnvelope(side), why())
      }
      return reached
    }
    return nil
  }

  /// Whether the equation's value, moving from `previous` to `current` along an input, takes a sign
  /// other than `sign`, that of every printed value, or moves against `direction`, the way the table
  /// runs along that input; a `direction` of 0 takes the way of the first change.
  private static func turns(
    from previous: Double,
    to current: Double,
    sign: Double,
    direction: inout Double
  ) -> Bool {
    if sign != 0, current * sign <= 0 { return true }
    guard abs(current - previous) > relativeEpsilon * max(abs(current), abs(previous), 1) else {
      return false
    }
    let change: Double = current > previous ? 1 : -1
    if direction == 0 { direction = change }
    return change != direction
  }

  /// The point the equation is read at: `point`, reached from the table's edge by moving the inputs
  /// beyond it one at a time, those on the side that worsens performance first. An input that
  /// ``sensibleExtent(_:table:input:side:edge:from:to:why:)`` stops short of its value, with the
  /// inputs before it moved, is held at the edge.
  private static func combined(
    _ equation: PackageEquation,
    table: PackageTable,
    outside: [Int: Refusal.Side],
    edge: [Double],
    to point: [Double],
    clamped: inout [String: Refusal.Side]
  ) throws(Refusal) -> [Double] {
    func rank(_ input: (key: Int, value: Refusal.Side)) -> (Int, Int) {
      (isClamped(table, input: input.key, side: input.value) ? 1 : 0, input.key)
    }
    var reached = edge
    var moved = [String]()
    for (index, side) in outside.sorted(by: { rank($0) < rank($1) }) {
      moved.append(table.inputs[index])
      let extent = try sensibleExtent(
        equation,
        table: table,
        input: index,
        side: side,
        edge: edge,
        from: reached,
        to: point[index]
      ) {
        "\(equation.name) stops describing \(table.key) with \(moved.joined(separator: ", ")) beyond its printed data together, so it gives no figure at \(PackageTable.cellText(table.inputs, point))"
      }
      if extent == nil {
        reached[index] = point[index]
      } else {
        moved.removeLast()
        clamped[table.inputs[index]] = side
      }
    }
    return reached
  }

  /// Whether the table's value rises (1) or falls (-1) as an input moves outward past its edge on
  /// `side`, from the printed value next inward; 0 when it is flat or can't be read there.
  private static func printedDirection(
    _ table: PackageTable,
    input index: Int,
    side: Refusal.Side,
    edge: [Double]
  ) throws(Refusal) -> Double {
    guard let inward = try table.printedValue(index, inwardFrom: edge[index], side: side) else {
      return 0
    }
    var inner = edge
    inner[index] = inward
    guard let atEdge = try? table.lookup(edge, mode: .interpolate),
      let atInner = try? table.lookup(inner, mode: .interpolate), atEdge.isFinite,
      atInner.isFinite, atEdge != atInner
    else { return 0 }
    return atEdge > atInner ? 1 : -1
  }

  /// A table's value read by its equation `name` at `point`, extrapolated beyond its printed values
  /// up to its bounds and as far as the equation keeps describing it. In grid mode, each input
  /// within its printed values is read at the more conservative printed value, as a lookup reads it.
  func equationValue(
    _ table: PackageTable,
    equation name: String,
    point given: [Double]
  ) throws(Refusal) -> Double {
    let requested = mode == .grid && !table.isBoolean ? try table.gridPoint(given) : given
    let edge = try table.edgePoint(requested)
    let outside = Self.sides(of: requested, beyond: edge)
    if outside.contains(where: { table.isUnlimited(input: $0.key, beyond: $0.value) }) {
      return try table.lookup(given, mode: mode)
    }
    let equation = try package.equation(name, configuration: configuration)
    var point = requested
    var clamped = [String: Refusal.Side]()
    for (index, side) in outside.sorted(by: { $0.key < $1.key }) {
      if let bound = try Self.bound(table, input: index, side: side, beyond: point[index]) {
        point[index] = bound
        clamped[table.inputs[index]] = side
      }
      if let extent = try Self.sensibleExtent(
        equation,
        table: table,
        input: index,
        side: side,
        edge: edge,
        from: edge,
        to: point[index],
        why: {
          "\(equation.name) stops describing \(table.key) along \(table.inputs[index]) beyond its printed \(edge[index].formatted), so it gives no figure at \(point[index].formatted)"
        }
      ) {
        point[index] = extent
        clamped[table.inputs[index]] = side
      }
    }
    point = try Self.combined(
      equation,
      table: table,
      outside: outside,
      edge: edge,
      to: point,
      clamped: &clamped
    )
    let value = try Self.value(of: equation, table: table, at: point)
    let atBlankCell = outside.isEmpty && Self.isBlank(table, at: point)
    if !outside.isEmpty || atBlankCell {
      try Self.guardSign(
        value,
        table: table,
        side: outside.min { $0.key < $1.key }?.value ?? .within
      )
    }
    let residual = try package.residual(table)
    readings.value.equations[table.key] = EquationReading(
      equation: name,
      rmse: residual.rmse(at: Dictionary(uniqueKeysWithValues: zip(table.inputs, point))),
      extrapolated: Dictionary(
        uniqueKeysWithValues: outside.map { (table.inputs[$0.key], $0.value) }
      ),
      clamped: clamped,
      atBlankCell: atBlankCell
    )
    return value
  }
}
