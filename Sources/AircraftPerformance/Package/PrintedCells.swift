/// A table's printed cells, nested by input in CSV order, with each input's values ascending.
///
/// The values an input is printed at under the same values of the inputs before it are a branch, a
/// range of the one array that holds all of that input's. The index there of each is the number of
/// the branch of the next input under it or, after the last input, of its cell.
final class PrintedCells: Sendable {
  /// The first input's only branch, or the only cell of a table without inputs.
  static let root = 0

  /// Each input's distinct printed values, ascending.
  let axes: [[Double]]

  /// Whether every printed value is above zero (1), below it (-1), or neither (0).
  let sign: Double

  private let levels: [Level]
  private let values: [Double]

  /// Every cell as `(inputs, value)`, ascending by its inputs in CSV order.
  var rows: [(point: [Double], value: Double)] {
    var rows = [(point: [Double], value: Double)]()
    rows.reserveCapacity(values.count)
    collect(under: Self.root, point: [], into: &rows)
    return rows
  }

  /// The distinct numbers in each column, the values' last.
  var columns: [Set<Double>] { axes.map { Set($0) } + [Set(values)] }

  /// Reads the cells of a table's CSV.
  ///
  /// - Throws: A ``Refusal`` where the columns aren't the table's inputs and a value, a row isn't of
  ///   finite numbers or prints a cell again, or a table without inputs has no value.
  init(_ csv: String, of table: PackageTable) throws(Refusal) {
    let rows = try PrintedRows(csv, of: table)
    let order = rows.ascending
    if let row = rows.firstRepeated(among: order) {
      let cell = PackageTable.cellText(table.inputs, rows.point(row))
      throw Refusal(.invalidPackage, "\(table.key) prints \(cell) twice")
    }
    if let line = rows.unreadable {
      throw Refusal(.invalidPackage, "\(table.key) has an unreadable row: \(line)")
    }
    if table.inputs.isEmpty, order.isEmpty {
      throw Refusal(
        .outsideEnvelope(.within),
        "\(table.identity) (\(table.key)) prints no value"
      )
    }
    levels = Self.levels(rows, order)
    values = order.map(rows.value)
    axes = levels.map(\.axis)
    sign = Self.sign(values)
  }

  private static func levels(_ rows: PrintedRows, _ order: [Int]) -> [Level] {
    var levels = (0..<rows.inputs).map { Level(startsBranch: $0 == 0) }
    var previous: Int?
    for row in order {
      let changed = previous.map { rows.firstDifference($0, row) } ?? 0
      for input in changed..<rows.inputs {
        levels[input].append(rows.point(row, input), startsBranch: input > changed)
      }
      previous = row
    }
    return levels.map(\.finished)
  }

  private static func sign(_ values: [Double]) -> Double {
    if values.allSatisfy({ $0 > 0 }) { return 1 }
    if values.allSatisfy({ $0 < 0 }) { return -1 }
    return 0
  }

  /// The value of a cell, by its number.
  func value(_ cell: Int) -> Double { values[cell] }

  /// The values an input is printed at in a branch, ascending, each at the index that is the number
  /// of the branch or cell under it.
  func keys(of input: Int, in branch: Int) -> ArraySlice<Double> {
    levels[input].keys(in: branch)
  }

  private func collect(
    under branch: Int,
    point: [Double],
    into rows: inout [(point: [Double], value: Double)]
  ) {
    guard point.count < levels.count else {
      rows.append((point, values[branch]))
      return
    }
    let keys = keys(of: point.count, in: branch)
    for index in keys.indices { collect(under: index, point: point + [keys[index]], into: &rows) }
  }

  /// One input's printed values, branch after branch.
  private struct Level {
    private var keys = [Double]()

    /// The index at which each branch starts, with the end of the last once ``finished``.
    private var starts: [UInt32]

    /// The distinct values, ascending.
    var axis: [Double] { Set(keys).sorted() }

    /// The level with its last branch ended, in arrays of just the size they need.
    var finished: Self {
      var level = self
      level.keys = keys.map(\.self)
      level.starts = (starts + [UInt32(keys.count)]).map(\.self)
      return level
    }

    init(startsBranch: Bool) { starts = startsBranch ? [0] : [] }

    func keys(in branch: Int) -> ArraySlice<Double> {
      keys[Int(starts[branch])..<Int(starts[branch + 1])]
    }

    mutating func append(_ key: Double, startsBranch: Bool) {
      if startsBranch { starts.append(UInt32(keys.count)) }
      keys.append(key)
    }
  }
}

extension ArraySlice<Double> {
  /// The index of the least of these ascending values that isn't below `x`, if any isn't.
  func firstIndex(atOrAbove x: Double) -> Index? {
    var (low, high) = (startIndex, endIndex)
    while low < high {
      let middle = low + (high - low) / 2
      if self[middle] >= x { high = middle } else { low = middle + 1 }
    }
    return low < endIndex ? low : nil
  }

  /// The index of `x` among these ascending values, if it is one of them.
  func sortedIndex(of x: Double) -> Index? {
    guard let index = firstIndex(atOrAbove: x), self[index] == x else { return nil }
    return index
  }
}
