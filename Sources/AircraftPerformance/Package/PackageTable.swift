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
  let quantity: String
  let inputs: [String]
  let conditions: VariationValues
  let hold: [String: String]
  let `where`: [Test]
  let datum: String?
  let categorical: [String: [String]]
  let unbounded: [String: String]
  let extrapolation: [String: (low: Double?, high: Double?)]
  let unit: String
  let status: DataStatus
  let equation: String?
  let inputUnits: [String: String]

  private let url: URL
  private let loaded = Mutex<Cells?>(nil)

  /// Whether the table answers yes (1) or no (0), reading between printed values the lesser of the
  /// two it lies between in either mode.
  var isBoolean: Bool { unit == "boolean" }

  /// The table's key in the manifest, `<document>/<path>`.
  var key: String { "\(document)/\(path)" }

  /// The table's key in `residuals.json`: its manifest key without the `.csv` extension.
  var residualKey: String { key.hasSuffix(".csv") ? String(key.dropLast(4)) : key }

  init(root: URL, key: String, entry: Manifest.Table) throws(Refusal) {
    guard let slash = key.firstIndex(of: "/") else {
      throw Refusal(.invalidPackage, "Table key \(key) has no document")
    }
    document = String(key[..<slash])
    path = String(key[key.index(after: slash)...])
    identity = entry.identity
    quantity = entry.quantity
    inputs = entry.inputs.map(\.name)
    conditions = entry.conditions
    hold = entry.hold
    self.where = try Test.list(entry.where)
    datum = entry.datum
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
    url = root.appending(path: document).appending(path: path)
  }

  /// The printed value next to `x` in the direction that worsens performance.
  static func conservative(_ name: String, _ x: Double, keys: [Double]) throws(Refusal) -> Double {
    guard let direction = Vocabulary.conservative[name] else {
      throw Refusal(
        .invalid,
        "\(name) has no conservative direction, so \(x.formatted) can't be read at a grid point"
      )
    }
    let next = direction > 0 ? keys.filter { $0 > x }.min() : keys.filter { $0 < x }.max()
    guard let next else {
      throw Refusal(.invalid, "\(name) \(x.formatted) has no more conservative printed value")
    }
    return next
  }

  /// A cell's inputs for a message, e.g. `weight 2900, altitude 0`.
  static func cellText(_ names: [String], _ values: [Double]) -> String {
    zip(names, values).map { "\($0) \($1.formatted)" }.joined(separator: ", ")
  }

  /// Every printed cell as `(inputs, value)`, in file order.
  func rows() throws(Refusal) -> [(point: [Double], value: Double)] { try cells().rows }

  /// The printed value at each cell.
  func cellValues() throws(Refusal) -> [[Double]: Double] { try cells().values }

  /// The table's value at the inputs, in CSV order.
  func lookup(_ point: [Double], mode: ReadMode) throws(Refusal) -> Double {
    try descend(try cells().tree, point: point, mode: mode, fixed: [])
  }

  /// The inputs where the lookup reads them: each moved to the printed edge its row holds it at,
  /// and, between two rows whose edges differ, as far between their edges as the input lies between
  /// the rows.
  func heldPoint(_ point: [Double]) throws(Refusal) -> [Double] {
    coordinates(try cells().tree, point: point, index: 0, place: held)
  }

  /// The nearest point within the printed cells: each input moved to the printed edge of its row, as
  /// ``heldPoint(_:)`` places it, whether or not the table holds it there.
  func edgePoint(_ point: [Double]) throws(Refusal) -> [Double] {
    coordinates(try cells().tree, point: point, index: 0) { _, x, keys in
      guard let first = keys.first, let last = keys.last else { return x }
      return min(max(x, first), last)
    }
  }

  /// The inputs where a grid lookup reads them, without the table's holds: each input between two
  /// printed values of its row moved to the more conservative of them, and each beyond its row left
  /// where it is, the inputs after it read along the row at that edge.
  func gridPoint(_ point: [Double]) throws(Refusal) -> [Double] {
    var node = try cells().tree
    var gridded = point
    for (index, name) in inputs.enumerated() {
      guard case .branch(let keys, let children) = node, let first = keys.first,
        let last = keys.last
      else { break }
      let x = point[index]
      if categorical[name] == nil, first < x, x < last, children[x] == nil {
        gridded[index] = try Self.conservative(name, x, keys: keys)
      }
      guard let child = children[min(max(gridded[index], first), last)] else { break }
      node = child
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
  func printedSign() throws(Refusal) -> Double {
    let values = try cells().rows.map(\.value)
    if values.allSatisfy({ $0 > 0 }) { return 1 }
    if values.allSatisfy({ $0 < 0 }) { return -1 }
    return 0
  }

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

  private func cells() throws(Refusal) -> Cells {
    try loaded.withLock { (loaded: inout Cells?) throws(Refusal) -> Cells in
      if let loaded { return loaded }
      let cells = try Cells(table: self, text: try read())
      loaded = cells
      return cells
    }
  }

  private func read() throws(Refusal) -> String {
    do {
      return try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw Refusal(.invalidPackage, "\(key) can't be read: \(error.localizedDescription)")
    }
  }

  private func blank(_ fixed: [Double]) -> Refusal {
    Refusal(
      .outsideEnvelope(.within),
      "\(identity) (\(key)) prints nothing at \(Self.cellText(inputs, fixed))"
    )
  }

  private func descend(
    _ node: Node,
    point: [Double],
    mode: ReadMode,
    fixed: [Double]
  ) throws(Refusal) -> Double {
    guard case .branch(let keys, let children) = node else {
      if case .value(let value) = node { return value }
      throw blank(fixed)
    }
    let index = fixed.count
    let name = inputs[index]
    if categorical[name] != nil {
      let coordinate = point[index]
      return try descend(
        try category(children, name: name, index: coordinate, fixed: fixed),
        point: point,
        mode: mode,
        fixed: fixed + [coordinate]
      )
    }
    let x = held(name, point[index], keys: keys)
    if isUnlimited(name, x, keys: keys) { return .infinity }
    guard let first = keys.first, let last = keys.last, first <= x, x <= last else {
      throw outside(name, x, keys: keys, fixed: fixed)
    }
    if let child = children[x] {
      return try descend(child, point: point, mode: mode, fixed: fixed + [x])
    }
    if mode == .grid, !isBoolean {
      let gridPoint = try Self.conservative(name, x, keys: keys)
      guard let child = children[gridPoint] else { throw blank(fixed + [gridPoint]) }
      return try descend(child, point: point, mode: mode, fixed: fixed + [gridPoint])
    }
    let high = keys.firstIndex { $0 > x } ?? keys.count
    let low = keys[high - 1]
    let upper = keys[high]
    guard let lowChild = children[low], let highChild = children[upper] else {
      throw blank(fixed + [children[low] == nil ? low : upper])
    }
    let below = try descend(lowChild, point: point, mode: mode, fixed: fixed + [low])
    let above = try descend(highChild, point: point, mode: mode, fixed: fixed + [upper])
    if isBoolean { return min(below, above) }
    if below.isInfinite || above.isInfinite {
      return try towardNoLimit(below, above, name: name, x: x, fixed: fixed)
    }
    return below + (above - below) * (x - low) / (upper - low)
  }

  private func coordinates(
    _ node: Node,
    point: [Double],
    index: Int,
    place: (String, Double, [Double]) -> Double
  ) -> [Double] {
    guard case .branch(let keys, let children) = node, index < point.count else { return [] }
    let name = inputs[index]
    let isCategorical = categorical[name] != nil
    let x = isCategorical ? point[index] : place(name, point[index], keys)
    if let child = children[x] {
      return [x] + coordinates(child, point: point, index: index + 1, place: place)
    }
    guard !isCategorical, let high = keys.firstIndex(where: { $0 > x }), high > 0,
      let lowChild = children[keys[high - 1]], let highChild = children[keys[high]]
    else { return [x] + point.dropFirst(index + 1) }
    let low = keys[high - 1]
    let fraction = (x - low) / (keys[high] - low)
    let below = coordinates(lowChild, point: point, index: index + 1, place: place)
    let above = coordinates(highChild, point: point, index: index + 1, place: place)
    return [x] + zip(below, above).map { $0 + ($1 - $0) * fraction }
  }

  private func isUnlimited(_ name: String, _ x: Double, keys: [Double]) -> Bool {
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
    _ children: [Double: Node],
    name: String,
    index: Double,
    fixed: [Double]
  ) throws(Refusal) -> Node {
    guard let child = children[index] else {
      let values = categorical[name] ?? []
      let value = Int(index) < values.count && index >= 0 ? values[Int(index)] : index.formatted
      throw Refusal(.noData, "\(identity) (\(key)) prints nothing for \(name) \(value)\(at(fixed))")
    }
    return child
  }

  private func held(_ name: String, _ x: Double, keys: [Double]) -> Double {
    guard let first = keys.first, let last = keys.last, let side = hold[name] else { return x }
    if x < first && (side == "below" || side == "both") { return first }
    if x > last && (side == "above" || side == "both") { return last }
    return x
  }

  private func outside(_ name: String, _ x: Double, keys: [Double], fixed: [Double]) -> Refusal {
    let printed: String
    let side: Refusal.Side
    if let first = keys.first, let last = keys.last {
      printed = "the printed \(first.formatted) to \(last.formatted)"
      side = x < first ? .below : .above
    } else {
      printed = "no printed values"
      side = .within
    }
    return Refusal(
      .outsideEnvelope(side),
      "\(identity) (\(key)): \(name) \(x.formatted) is outside \(printed)\(at(fixed))"
    )
  }

  private func at(_ fixed: [Double]) -> String {
    fixed.isEmpty ? "" : " at \(Self.cellText(Array(inputs.prefix(fixed.count)), fixed))"
  }

  /// The cells nested by input, in CSV order.
  fileprivate indirect enum Node: Sendable {
    case value(Double)
    case branch(keys: [Double], children: [Double: Self])
  }

  private struct Cells: Sendable {
    let rows: [(point: [Double], value: Double)]
    let values: [[Double]: Double]
    let tree: Node

    /// Each input's distinct printed values, ascending.
    let axes: [[Double]]

    init(table: PackageTable, text: String) throws(Refusal) {
      let lines = text.split(whereSeparator: \.isNewline).filter { !$0.isEmpty }
      guard let header = lines.first else {
        throw Refusal(.invalidPackage, "\(table.key) is empty")
      }
      let columns = header.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
      guard Array(columns.dropLast()) == table.inputs else {
        throw Refusal(
          .invalidPackage,
          "\(table.key) has columns \(Array(columns.dropLast())), but the manifest declares \(table.inputs)"
        )
      }
      var rows = [(point: [Double], value: Double)]()
      var values = [[Double]: Double]()
      for line in lines.dropFirst() {
        let fields = line.split(separator: ",", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == fields.count, numbers.count == table.inputs.count + 1,
          numbers.allSatisfy(\.isFinite)
        else {
          throw Refusal(.invalidPackage, "\(table.key) has an unreadable row: \(line)")
        }
        let point = Array(numbers.dropLast())
        guard values[point] == nil else {
          throw Refusal(
            .invalidPackage,
            "\(table.key) prints \(PackageTable.cellText(table.inputs, point)) twice"
          )
        }
        rows.append((point, numbers[numbers.count - 1]))
        values[point] = numbers[numbers.count - 1]
      }
      self.rows = rows
      self.values = values
      axes = table.inputs.indices.map { index in Set(rows.map { $0.point[index] }).sorted() }
      if table.inputs.isEmpty {
        guard let value = values[[]] else {
          throw Refusal(
            .outsideEnvelope(.within),
            "\(table.identity) (\(table.key)) prints no value"
          )
        }
        tree = .value(value)
      } else {
        tree = Self.node(values.map { ($0.key[...], $0.value) })
      }
    }

    private static func node(_ cells: [(ArraySlice<Double>, Double)]) -> Node {
      if let (point, value) = cells.first, point.isEmpty { return .value(value) }
      let grouped = Dictionary(grouping: cells) { $0.0.first ?? 0 }
      let children = grouped.mapValues { group in node(group.map { ($0.0.dropFirst(), $0.1) }) }
      return .branch(keys: children.keys.sorted(), children: children)
    }
  }
}
