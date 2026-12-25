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

/// One table read by its equation.
public struct EquationReading: Sendable, Hashable {
  /// The equation's name.
  public let equation: String

  /// How uncertain the equation's value is where it was read, as one standard deviation in the
  /// table's unit: its typical error at the printed values nearest there, and beyond the printed
  /// values also what that error grows by with distance, where the package says how it does.
  ///
  /// About a third of true values lie further than this from the equation's, and some much further.
  ///
  /// Of a segment that read the equation at both its ends, it is the greater of theirs.
  public let uncertainty: Double

  /// Each input beyond the table's printed values, by the side it lies on: the equation was
  /// extrapolated along it, but for one of ``clamped`` held at the printed edge. For a segment, that
  /// is the side its start lies on where its ends are beyond either side.
  public let extrapolated: [String: Refusal.Side]

  /// The inputs of ``extrapolated`` that the equation was read beyond the printed values of, each
  /// with the printed value it was read beyond.
  let readBeyond: [Refusal.OutsideInput]

  /// Each input the equation was read short of, and where it was read. On the side of an input that
  /// improves performance, the equation is read at the bound the table declares instead of beyond it,
  /// or where it declares none, no further than the equation describes the table, so the figure is
  /// conservative.
  public let clamped: [HeldInput]

  /// Whether the inputs lie within the printed values but on a cell the table leaves blank.
  public let atBlankCell: Bool

  /// Whether the equation was read where the table prints nothing.
  public var isOutsideData: Bool { atBlankCell || !extrapolated.isEmpty }

  /// Those of ``clamped`` that the equation was read at the table's printed edge for, rather than
  /// beyond it.
  var clampedToEdge: Set<String> {
    Set(clamped.map(\.variable.rawValue)).subtracting(readBeyond.map(\.variable))
  }

  /// This reading, with what lay beyond the table's printed values in another of the same table.
  func joined(with other: Self) -> Self {
    Self(
      equation: equation,
      uncertainty: max(uncertainty, other.uncertainty),
      extrapolated: extrapolated.merging(other.extrapolated) { own, _ in own },
      readBeyond: (readBeyond + other.readBeyond).uniqued(),
      clamped: (clamped + other.clamped).uniqued(),
      atBlankCell: atBlankCell || other.atBlankCell
    )
  }
}

/// A shift of one table's equation wherever a calculation reads it, to find how far a figure depends
/// on it.
struct EquationShift: Sendable, Hashable {
  /// The table's key.
  let table: String

  /// Whether to shift it at a segment's start, rather than at its end or for a figure at one point.
  let isAtStart: Bool

  /// How far to shift it, in standard deviations of its value at each point it is read at.
  var deviations = 1.0
}

/// What an evaluation read by equation, and the tables in its dataflow that name no equation.
struct EquationReadings {
  var equations = [String: EquationReading]()
  var uncovered = Set<String>()
  var corrections = [String: Refusal.Side]()
  var clampedCorrections = [String: Refusal.Side]()

  /// A shift of each equation read, by table.
  func shifts(atStart isAtStart: Bool) -> [EquationShift] {
    equations.keys.sorted().map { EquationShift(table: $0, isAtStart: isAtStart) }
  }

  /// Adds what another evaluation read.
  mutating func merge(_ other: Self) {
    equations.merge(other.equations) { $1 }
    uncovered.formUnion(other.uncovered)
    corrections.merge(other.corrections) { $1 }
    clampedCorrections.merge(other.clampedCorrections) { $1 }
  }
}

extension PerformancePackage {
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
      if uncertaintyExponent == nil, loaded.values.contains(where: { $0.growth != nil }) {
        throw Refusal(
          .invalidPackage,
          "residuals.json says how an error grows, but the manifest gives no exponent for it"
        )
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

  /// The input at `index`, whose `value` lies beyond the printed `edge` on `side`.
  private static func outsideInput(
    _ table: PackageTable,
    input index: Int,
    side: Refusal.Side,
    value: Double,
    edge: [Double]
  ) -> Refusal.OutsideInput {
    .init(variable: table.inputs[index], value: value, nearest: edge[index], side: side)
  }

  /// Whether an input beyond its table on `side` is read short of its value rather than refused.
  private static func isClamped(_ table: PackageTable, input index: Int, side: Refusal.Side) -> Bool
  {
    table.conservative[table.inputs[index]]?.worsens(toward: side) == false
  }

  /// The bound the table declares that `x` lies beyond on `side`, which the input is read at; refuses
  /// unless the input improves performance there.
  private static func bound(
    _ table: PackageTable,
    input index: Int,
    side: Refusal.Side,
    beyond x: Double,
    edge: [Double]
  ) throws(Refusal) -> Double? {
    guard let bound = table.extrapolationBound(input: index, side: side),
      side == .below ? x < bound : x > bound
    else { return nil }
    guard isClamped(table, input: index, side: side) else {
      throw Refusal(
        .outsideEnvelope(side),
        "\(table.key) describes nothing at \(table.inputs[index]) \(x.formatted), beyond \(bound.formatted)",
        outsideInput: outsideInput(table, input: index, side: side, value: x, edge: edge)
      )
    }
    return bound
  }

  /// The furthest value of one input, from its value at the table's edge in `start` toward
  /// `target`, up to which the equation keeps the sign of every printed value and the direction the
  /// table runs in along it at `edge`, or `nil` when it keeps both all the way. Refuses instead,
  /// saying `why` and blaming `culprit`, unless the input improves performance there.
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
    blaming culprit: Refusal.OutsideInput?,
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
        throw Refusal(.outsideEnvelope(side), why(), outsideInput: culprit)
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
  /// beyond it on sides the table bounds, together, and then the `others` one at a time, those on the
  /// side that worsens performance first. An input that
  /// ``sensibleExtent(_:table:input:side:edge:from:to:why:)`` stops short of its value, with the
  /// inputs before it moved, is held at the edge.
  private static func combined(
    _ equation: PackageEquation,
    table: PackageTable,
    others: [Int: Refusal.Side],
    edge: [Double],
    to point: [Double],
    clamped: inout [String: Refusal.Side]
  ) throws(Refusal) -> [Double] {
    func rank(_ input: (key: Int, value: Refusal.Side)) -> (Int, Int) {
      (isClamped(table, input: input.key, side: input.value) ? 1 : 0, input.key)
    }
    var reached = point
    for index in others.keys { reached[index] = edge[index] }
    var moved = point.indices.filter { reached[$0] != edge[$0] }.map { table.inputs[$0] }
    for (index, side) in others.sorted(by: { rank($0) < rank($1) }) {
      moved.append(table.inputs[index])
      let extent = try sensibleExtent(
        equation,
        table: table,
        input: index,
        side: side,
        edge: edge,
        from: reached,
        to: point[index],
        blaming: moved.count == 1
          ? outsideInput(table, input: index, side: side, value: point[index], edge: edge) : nil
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
  /// up to the bounds the table gives, which hold together, and on a side it gives none, as far as
  /// the equation keeps describing it. In grid mode, each input within its printed values is read
  /// at the more conservative printed value, as a lookup reads it. Beyond a side the table sets no
  /// limit on, the value is the lookup's and there is no reading.
  func equationValue(
    _ table: PackageTable,
    equation name: String,
    point given: [Double],
    uncorrected: [String: Double] = [:]
  ) throws(Refusal) -> (value: Double, reading: EquationReading?) {
    let requested = mode == .grid && !table.isBoolean ? try table.gridPoint(given) : given
    let edge = try table.edgePoint(requested)
    let outside = Self.sides(of: requested, beyond: edge)
    if outside.contains(where: { table.isUnlimited(input: $0.key, beyond: $0.value) }) {
      let value = try table.lookup(given, mode: mode)
      try record(held: given, of: table, uncorrected: uncorrected)
      return (value, nil)
    }
    let equation = try package.equation(name, configuration: configuration)
    var point = requested
    var clamped = [String: Refusal.Side]()
    let bounded = outside.filter {
      table.extrapolationBound(input: $0.key, side: $0.value) != nil
    }
    for (index, side) in bounded.sorted(by: { $0.key < $1.key }) {
      if let bound = try Self.bound(
        table,
        input: index,
        side: side,
        beyond: point[index],
        edge: edge
      ) {
        point[index] = bound
        clamped[table.inputs[index]] = side
      }
    }
    let others = outside.filter { bounded[$0.key] == nil }
    for (index, side) in others.sorted(by: { $0.key < $1.key }) {
      if let extent = try Self.sensibleExtent(
        equation,
        table: table,
        input: index,
        side: side,
        edge: edge,
        from: edge,
        to: point[index],
        blaming: Self.outsideInput(
          table,
          input: index,
          side: side,
          value: point[index],
          edge: edge
        ),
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
      others: others,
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
    let uncertainty = try package.residual(table).uncertainty(
      at: point,
      edge: clamped.isEmpty ? edge : try table.edgePoint(point),
      of: table.inputs,
      exponent: package.uncertaintyExponent
    )
    let reading = EquationReading(
      equation: name,
      uncertainty: uncertainty,
      extrapolated: Dictionary(
        uniqueKeysWithValues: outside.map { (table.inputs[$0.key], $0.value) }
      ),
      readBeyond: outside.filter { point[$0.key] != edge[$0.key] }
        .sorted { $0.key < $1.key }
        .map { index, side in
          var input = Self.outsideInput(
            table,
            input: index,
            side: side,
            value: given[index],
            edge: edge
          )
          input.given = uncorrected[input.variable]
          return input
        },
      clamped: clamped.sorted { $0.key < $1.key }.compactMap { name, side in
        table.inputs.firstIndex(of: name).map { index in
          HeldInput(
            table: table.key,
            identity: Identity(rawValue: table.identity),
            variable: Variable(rawValue: name),
            value: given[index],
            heldAt: point[index],
            side: side,
            given: uncorrected[name]
          )
        }
      },
      atBlankCell: atBlankCell
    )
    readings.value.equations[table.key] = reading
    return (value + deviations(of: table) * uncertainty, reading)
  }

  /// How many standard deviations to shift a table's equation by.
  private func deviations(of table: PackageTable) -> Double {
    guard let shift, shift.table == table.key, !table.isBoolean else { return 0 }
    return shift.deviations
  }
}
