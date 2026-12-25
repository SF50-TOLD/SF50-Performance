import Foundation
import Synchronization

/// How a lookup reads between printed values.
public enum ReadMode: Sendable, Hashable {
  /// Interpolate linearly between printed cells.
  case interpolate

  /// Read the next more conservative printed value of each input, as many manuals instruct.
  case grid
}

/// A declared table and its printed cells, read from its CSV when first looked up.
final class PackageTable: Sendable {
  let document: String
  let path: String
  let identity: String
  let phase: Phase?
  let quantity: String
  let inputs: [String]
  let conditions: VariationValues
  let hold: [String: String]
  let `where`: [Test]
  let datum: String?
  let screen: TableScreen?
  let categorical: [String: [String]]
  let unbounded: [String: String]
  let extrapolation: [String: (low: Double?, high: Double?)]
  let unit: String
  let status: DataStatus

  /// The status of each cell that has one of its own, by its inputs in CSV order.
  let cellStatuses: [[Double]: DataStatus]
  let equation: String?
  let inputUnits: [String: String]

  /// Each input's worse side, where it has one: what the table says of it, else its variable's.
  let conservative: [String: WorseSide]

  /// The keys of the tables it takes the place of wherever it applies too.
  let supersedes: Set<String>

  /// What its printed figures already allow for.
  let assumptions: [PrintedAssumption]

  /// The package's directory.
  private let root: URL
  private let loaded = Mutex<PrintedCells?>(nil)

  /// Whether the table answers yes (1) or no (0), reading between printed values the lesser of the
  /// two it lies between in either mode.
  var isBoolean: Bool { unit == "boolean" }

  /// The table's key in the manifest, `<document>/<path>`.
  var key: String { "\(document)/\(path)" }

  /// The table's key in `residuals.json`: its manifest key without the `.csv` extension.
  var residualKey: String { key.hasSuffix(".csv") ? String(key.dropLast(4)) : key }

  init(
    root: URL,
    key: String,
    entry: Manifest.Table,
    variables: [String: VariableDeclaration],
    errata: [Manifest.Erratum]
  ) throws(Refusal) {
    guard let slash = key.firstIndex(of: "/") else {
      throw Refusal(.invalidPackage, "Table key \(key) has no document")
    }
    document = String(key[..<slash])
    path = String(key[key.index(after: slash)...])
    cellStatuses = try Self.cellStatuses(
      errata,
      path: String(key[key.index(after: slash)...]),
      inputs: entry.inputs.map(\.name)
    )
    identity = entry.identity
    phase = Phase(rawValue: entry.phase)
    quantity = entry.quantity
    inputs = entry.inputs.map(\.name)
    conservative = entry.inputs.reduce(into: [:]) { sides, input in
      if let own = entry.conservative?[input.name] {
        sides[input.name] = own
      } else {
        sides[input.name] = variables[input.name]?.worse
      }
    }
    supersedes = Set(entry.supersedes ?? [])
    assumptions = (entry.assumptions ?? []).map(PrintedAssumption.init)
    conditions = entry.conditions
    hold = entry.hold
    self.where = try Test.list(entry.where)
    datum = entry.datum
    screen = try entry.obstacle.map { obstacle throws(Refusal) in
      try TableScreen(obstacle, of: key)
    }
    categorical = entry.inputs.reduce(into: [:]) { categorical, input in
      if let values = input.values { categorical[input.name] = values }
    }
    unbounded = entry.unbounded ?? [:]
    var extrapolation = [String: (low: Double?, high: Double?)]()
    for (input, range) in entry.extrapolation ?? [:] {
      guard range.count == 2 else {
        throw Refusal(
          .invalidPackage,
          "\(key) gives \(input) an extrapolation range without two bounds"
        )
      }
      extrapolation[input] = (range[0], range[1])
    }
    self.extrapolation = extrapolation
    unit = entry.unit
    status = try DataStatus.decoding(entry.status)
    equation = entry.equation
    inputUnits = entry.inputs.reduce(into: [:]) { $0[$1.name] = $1.unit }
    self.root = root
  }

  /// The printed value next to `x` in the direction that worsens performance.
  static func conservative(
    _ name: String,
    _ x: Double,
    keys: some Collection<Double>,
    side: WorseSide?
  ) throws(Refusal) -> Double {
    guard let side else {
      throw Refusal(
        .invalid,
        "\(name) has no conservative direction, so \(x.formatted) can't be read at a grid point"
      )
    }
    let next =
      side == .higher ? keys.lazy.filter { $0 > x }.min() : keys.lazy.filter { $0 < x }.max()
    guard let next else {
      throw Refusal(.invalid, "\(name) \(x.formatted) has no more conservative printed value")
    }
    return next
  }

  private static func cellStatuses(
    _ errata: [Manifest.Erratum],
    path: String,
    inputs: [String]
  ) throws(Refusal) -> [[Double]: DataStatus] {
    var statuses = [[Double]: DataStatus]()
    for erratum in errata where erratum.table == path {
      guard let status = erratum.status else { continue }
      let cell = inputs.compactMap { erratum.cell?[$0] }
      guard cell.count == inputs.count else {
        throw Refusal(.invalidPackage, "An erratum of \(path) doesn't name one of its cells")
      }
      statuses[cell] = try DataStatus.decoding(status)
    }
    return statuses
  }

  /// A cell's inputs for a message, e.g. `weight 2900, altitude 0`.
  static func cellText(_ names: [String], _ values: [Double]) -> String {
    zip(names, values).map { "\($0) \($1.formatted)" }.joined(separator: ", ")
  }

  /// Every printed cell as `(inputs, value)`, ascending by its inputs in CSV order.
  func rows() throws(Refusal) -> [(point: [Double], value: Double)] { try cells().rows }

  /// The printed value at each cell.
  func cellValues() throws(Refusal) -> [[Double]: Double] {
    Dictionary(uniqueKeysWithValues: try cells().rows.map { ($0.point, $0.value) })
  }

  /// The distinct numbers in each column, the values' last, read without keeping the cells of a table
  /// no lookup has read. Each column of a table that can't be read, which a lookup refuses, has none.
  func printedColumns() -> [Set<Double>] {
    if let cells = loaded.withLock(\.self) { return cells.columns }
    var columns = [Set<Double>](repeating: [], count: inputs.count + 1)
    guard let lines = try? read().split(whereSeparator: \.isNewline).dropFirst() else {
      return columns
    }
    var previous = [Substring](repeating: "", count: columns.count)
    for line in lines {
      for (index, field) in line.split(separator: ",").enumerated()
      where index < columns.count && field != previous[index] {
        previous[index] = field
        if let number = Double(field.trimmingCharacters(in: .whitespaces)) {
          columns[index].insert(number)
        }
      }
    }
    return columns
  }

  /// Refuses a table whose CSV can't be read.
  func checkCells() throws(Refusal) { _ = try cells() }

  /// The table's value at the inputs, in CSV order.
  func lookup(_ point: [Double], mode: ReadMode) throws(Refusal) -> Double {
    try read(point, mode: mode).value
  }

  /// The table's value at the inputs, in CSV order, and which of the cells it is read from have a
  /// status of their own.
  func read(_ point: [Double], mode: ReadMode) throws(Refusal)
    -> (value: Double, cells: Set<[Double]>)
  {
    var descent = Descent(cells: try cells(), point: point, mode: mode)
    let value = try descend(PrintedCells.root, &descent)
    return (value, descent.marked)
  }

  /// The cells with a status of their own that a lookup at the inputs reads, none where it gives no
  /// value there.
  func cellsWithStatus(at point: [Double], mode: ReadMode) -> Set<[Double]> {
    guard !cellStatuses.isEmpty else { return [] }
    return (try? read(point, mode: mode).cells) ?? []
  }

  /// What the table's status, and those of the cells read, give its value.
  func contributions(cells: Set<[Double]>) -> Set<StatusContribution> {
    var contributions = StatusContribution.declared(status, .table, key)
    for cell in cells {
      guard let status = cellStatuses[cell] else { continue }
      contributions.formUnion(
        StatusContribution.declared(status, .cell, "\(key) at \(Self.cellText(inputs, cell))")
      )
    }
    return contributions
  }

  /// The inputs where the lookup reads them: each moved to the printed edge its row holds it at,
  /// and, between two rows whose edges differ, as far between their edges as the input lies between
  /// the rows.
  func heldPoint(_ point: [Double]) throws(Refusal) -> [Double] {
    coordinates(try cells(), PrintedCells.root, point: point, index: 0, place: held)
  }

  /// The nearest point within the printed cells: each input moved to the printed edge of its row, as
  /// ``heldPoint(_:)`` places it, whether or not the table holds it there.
  func edgePoint(_ point: [Double]) throws(Refusal) -> [Double] {
    coordinates(try cells(), PrintedCells.root, point: point, index: 0) { _, x, keys in
      guard let first = keys.first, let last = keys.last else { return x }
      return min(max(x, first), last)
    }
  }

  /// The inputs where a grid lookup reads them, without the table's holds: each input between two
  /// printed values of its row moved to the more conservative of them, and each beyond its row left
  /// where it is, the inputs after it read along the row at that edge.
  func gridPoint(_ point: [Double]) throws(Refusal) -> [Double] {
    let cells = try cells()
    var branch = PrintedCells.root
    var gridded = point
    for (index, name) in inputs.enumerated() {
      let keys = cells.keys(of: index, in: branch)
      guard let first = keys.first, let last = keys.last else { break }
      let x = point[index]
      if categorical[name] == nil, first < x, x < last, keys.sortedIndex(of: x) == nil {
        gridded[index] = try Self.conservative(name, x, keys: keys, side: conservative[name])
      }
      guard let child = keys.sortedIndex(of: min(max(gridded[index], first), last)) else { break }
      branch = child
    }
    return gridded
  }

  /// The printed value of an input next to `x` toward the inside of the table: the greatest printed
  /// value below it when `side` is above, the least above it when `side` is below.
  func printedValue(_ index: Int, inwardFrom x: Double, side: Refusal.Side) throws(Refusal)
    -> Double?
  {
    let values = try cells().axes[index]
    return side == .above ? values.last { $0 < x } : values.first { $0 > x }
  }

  /// The distance between an input's least and greatest printed values.
  func printedSpan(_ index: Int) throws(Refusal) -> Double {
    let values = try cells().axes[index]
    guard let first = values.first, let last = values.last else { return 0 }
    return last - first
  }

  /// Whether every printed value is above zero (1), below it (-1), or neither (0).
  func printedSign() throws(Refusal) -> Double { try cells().sign }

  /// Whether an input beyond the printed values on `side` reads as no limit.
  func isUnlimited(input index: Int, beyond side: Refusal.Side) -> Bool {
    guard let declared = unbounded[inputs[index]] else { return false }
    return declared == "both" || (side == .below ? declared == "below" : declared == "above")
  }

  /// The bound beyond which the table's equation describes nothing that can happen along an input
  /// on `side`, when the table declares one.
  func extrapolationBound(input index: Int, side: Refusal.Side) -> Double? {
    guard let range = extrapolation[inputs[index]] else { return nil }
    return side == .below ? range.low : range.high
  }

  private func cells() throws(Refusal) -> PrintedCells {
    try loaded.withLock { (loaded: inout PrintedCells?) throws(Refusal) -> PrintedCells in
      if let loaded { return loaded }
      let cells = try PrintedCells(try read(), of: self)
      loaded = cells
      return cells
    }
  }

  private func read() throws(Refusal) -> String {
    let url = root.appending(path: document).appending(path: path)
    do {
      return try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw Refusal(.invalidPackage, "\(key) can't be read: \(error.localizedDescription)")
    }
  }

  /// The value under a branch of the input after those of the descent's path, or that of the cell the
  /// path leads to.
  private func descend(_ branch: Int, _ descent: inout Descent) throws(Refusal) -> Double {
    let index = descent.path.count
    guard index < inputs.count else {
      if cellStatuses[descent.path] != nil { descent.marked.insert(descent.path) }
      return descent.cells.value(branch)
    }
    let name = inputs[index]
    let keys = descent.cells.keys(of: index, in: branch)
    if categorical[name] != nil {
      let x = descent.point[index]
      let child = try category(keys, name: name, index: x, fixed: descent.path)
      return try descend(child, at: x, &descent)
    }
    let x = held(name, descent.point[index], keys: keys)
    if isUnlimited(name, x, keys: keys) { return .infinity }
    guard let first = keys.first, first <= x, let high = keys.firstIndex(atOrAbove: x) else {
      throw outside(name, x, keys: keys, fixed: descent.path)
    }
    if keys[high] == x { return try descend(high, at: x, &descent) }
    let low = high - 1
    if descent.mode == .grid, !isBoolean {
      let gridPoint = try Self.conservative(name, x, keys: keys, side: conservative[name])
      return try descend(gridPoint > x ? high : low, at: gridPoint, &descent)
    }
    let below = try descend(low, at: keys[low], &descent)
    let above = try descend(high, at: keys[high], &descent)
    if isBoolean { return min(below, above) }
    if below.isInfinite || above.isInfinite {
      return try towardNoLimit(below, above, name: name, x: x, fixed: descent.path)
    }
    return below + (above - below) * (x - keys[low]) / (keys[high] - keys[low])
  }

  private func descend(_ child: Int, at x: Double, _ descent: inout Descent) throws(Refusal)
    -> Double
  {
    descent.path.append(x)
    defer { descent.path.removeLast() }
    return try descend(child, &descent)
  }

  private func coordinates(
    _ cells: PrintedCells,
    _ branch: Int,
    point: [Double],
    index: Int,
    place: (String, Double, ArraySlice<Double>) -> Double
  ) -> [Double] {
    guard index < inputs.count, index < point.count else { return [] }
    let keys = cells.keys(of: index, in: branch)
    let name = inputs[index]
    let isCategorical = categorical[name] != nil
    let x = isCategorical ? point[index] : place(name, point[index], keys)
    if let child = keys.sortedIndex(of: x) {
      return [x] + coordinates(cells, child, point: point, index: index + 1, place: place)
    }
    guard !isCategorical, let high = keys.firstIndex(atOrAbove: x), high > keys.startIndex else {
      return [x] + point.dropFirst(index + 1)
    }
    let low = high - 1
    let fraction = (x - keys[low]) / (keys[high] - keys[low])
    let below = coordinates(cells, low, point: point, index: index + 1, place: place)
    let above = coordinates(cells, high, point: point, index: index + 1, place: place)
    return [x] + zip(below, above).map { $0 + ($1 - $0) * fraction }
  }

  private func isUnlimited(_ name: String, _ x: Double, keys: ArraySlice<Double>) -> Bool {
    guard let first = keys.first, let last = keys.last, let side = unbounded[name] else {
      return false
    }
    return (x < first && (side == "below" || side == "both"))
      || (x > last && (side == "above" || side == "both"))
  }

  private func towardNoLimit(
    _ below: Double,
    _ above: Double,
    name: String,
    x: Double,
    fixed: [Double]
  ) throws(Refusal) -> Double {
    if below == above { return below }
    throw Refusal(
      .outsideEnvelope(.within),
      "\(identity) (\(key)): \(name) \(x.formatted) lies between a printed limit and none\(at(fixed))"
    )
  }

  private func category(
    _ keys: ArraySlice<Double>,
    name: String,
    index: Double,
    fixed: [Double]
  ) throws(Refusal) -> Int {
    guard let child = keys.sortedIndex(of: index) else {
      let values = categorical[name] ?? []
      let value = Int(index) < values.count && index >= 0 ? values[Int(index)] : index.formatted
      throw Refusal(.noData, "\(identity) (\(key)) prints nothing for \(name) \(value)\(at(fixed))")
    }
    return child
  }

  private func held(_ name: String, _ x: Double, keys: ArraySlice<Double>) -> Double {
    guard let first = keys.first, let last = keys.last, let side = hold[name] else { return x }
    if x < first && (side == "below" || side == "both") { return first }
    if x > last && (side == "above" || side == "both") { return last }
    return x
  }

  private func outside(_ name: String, _ x: Double, keys: ArraySlice<Double>, fixed: [Double])
    -> Refusal
  {
    let printed: String
    let input: Refusal.OutsideInput?
    if let first = keys.first, let last = keys.last {
      printed = "the printed \(first.formatted) to \(last.formatted)"
      input =
        x < first
        ? .init(variable: name, value: x, nearest: first, side: .below)
        : .init(variable: name, value: x, nearest: last, side: .above)
    } else {
      printed = "no printed values"
      input = nil
    }
    return Refusal(
      .outsideEnvelope(input?.side ?? .within),
      "\(identity) (\(key)): \(name) \(x.formatted) is outside \(printed)\(at(fixed))",
      outsideInput: input
    )
  }

  private func at(_ fixed: [Double]) -> String {
    fixed.isEmpty ? "" : " at \(Self.cellText(Array(inputs.prefix(fixed.count)), fixed))"
  }

  /// A lookup on its way through the cells.
  private struct Descent {
    let cells: PrintedCells
    let point: [Double]
    let mode: ReadMode

    /// The printed values read at, of the inputs passed so far.
    var path = [Double]()

    /// The cells read that have a status of their own.
    var marked = Set<[Double]>()
  }
}
