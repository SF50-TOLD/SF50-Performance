import Foundation

/// A data table for multi-dimensional interpolation of performance data.
///
/// ``DataTable`` loads CSV data representing digitized AFM charts and performs
/// 1D, 2D, or 3D linear interpolation to compute performance values for
/// arbitrary inputs within the table's range.
///
/// ## Data Format
///
/// CSV files should have N input columns followed by 1 output column. For example,
/// a 3D takeoff distance table has columns: weight, altitude, temperature, distance.
///
/// ## Interpolation
///
/// The table automatically detects dimensionality and uses the appropriate method:
///
/// - **1D**: Linear interpolation between two bounding points
/// - **2D**: Bilinear interpolation between four corner points
/// - **3D**: Trilinear interpolation between eight corner points
///
/// ## Out-of-Bounds Handling
///
/// When inputs fall outside the table's range, behavior depends on the
/// ``Clamping`` mode:
///
/// - ``Clamping/none``: Returns offscale low or high, carrying no figure
/// - ``Clamping/clampLow``: Holds at the minimum, returns offscale high if above max
/// - ``Clamping/clampHigh``: Holds at the maximum, returns offscale low if below min
/// - ``Clamping/clampBoth``: Holds at either bound
///
/// A held input still produces a figure, but it comes back as the clamped payload of an offscale
/// result rather than as a definite value: the table is answering for an input it does not cover,
/// and the reader is told so.
final class DataTable: Sendable {
  private typealias Row = [Double]

  /// The largest absolute difference at which two grid values are considered an
  /// exact match when scanning rows for the requested inputs.
  private static let matchEpsilon = 1e-10

  /// Relative factor applied to a dimension's bound magnitude to derive the
  /// clamping tolerance, providing margin above `Double`'s precision.
  private static let clampToleranceFactor = 1e-9

  private let data: [Row]
  private let nInputs: Int

  /// The input each input column holds, in column order, as the header names them; `nil` for a
  /// column whose name isn't a ``TableInput``. Empty for a table built without a header.
  let columns: [TableInput?]

  /// For each input dimension, the sorted-ascending array of unique axis values.
  private let sortedAxes: [[Double]]

  /// Per-dimension minimum and maximum input values.
  private let dimMin: [Double],
    dimMax: [Double]

  /// Maps an exact grid coordinate to that row's output value.
  private let cornerIndex: [CornerKey: Double]

  /// Returns all data rows for iteration
  var rows: [[Double]] {
    return data
  }

  /// Creates a data table by loading CSV data from a file URL.
  ///
  /// - Parameter fileURL: The URL of the CSV file to load.
  /// - Throws: `Errors.badEncoding` if the file cannot be decoded as UTF-8.
  convenience init(fileURL: URL) throws {
    let data = try Data(contentsOf: fileURL)
    guard let string = String(data: data, encoding: .utf8) else {
      throw Errors.badEncoding
    }
    self.init(csv: string)
  }

  /// Creates a data table from a CSV string.
  ///
  /// The CSV format should have N input columns followed by 1 output column.
  /// Each row is parsed as comma-separated floating-point values; a row with no numeric value is
  /// the header, which names the columns.
  ///
  /// - Parameter csv: A string containing CSV data with numeric values.
  convenience init(csv: String) {
    let lines = csv.split(whereSeparator: \.isNewline).map { line in
      line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    let rows = lines.map { $0.compactMap { Double($0) } }.filter { !$0.isEmpty },
      header = lines.first { $0.allSatisfy { Double($0) == nil } } ?? []
    self.init(data: rows, columns: header.dropLast().map { TableInput(columnName: $0) })
  }

  /// Creates a data table from raw data arrays.
  ///
  /// Each inner array should contain N input values followed by 1 output value.
  ///
  /// The sorted axes, per-dimension bounds and corner index used by the interpolation hot path
  /// are computed here once; the table is immutable thereafter.
  ///
  /// - Parameters:
  ///   - data: A 2D array where each row contains input values followed by an output value.
  ///   - columns: The input each input column holds, or empty to look values up by position only.
  init(data: [[Double]], columns: [TableInput?] = []) {
    let nInputs = (data.first?.count ?? 1) - 1
    self.data = data
    self.nInputs = nInputs
    self.columns = columns

    guard !data.isEmpty, nInputs > 0 else {
      sortedAxes = []
      dimMin = []
      dimMax = []
      cornerIndex = [:]
      return
    }

    let columns = (0..<nInputs).map { dim in data.map { $0[dim] } }
    sortedAxes = columns.map { Array(Set($0)).sorted() }
    dimMin = sortedAxes.map { $0.first! }
    dimMax = sortedAxes.map { $0.last! }
    cornerIndex = data.reduce(into: [:]) { index, row in
      index[CornerKey(coordinates: Array(row.prefix(nInputs)))] = row.last!
    }
  }

  /// Performs multi-dimensional linear interpolation to compute an output value for the given inputs.
  ///
  /// This method supports 1D, 2D, and 3D interpolation. For exact matches in the data table,
  /// the exact value is returned. Otherwise, linear interpolation is performed between
  /// surrounding data points.
  ///
  /// - Parameters:
  ///   - inputs: An array of input values with length matching the table's input-column count.
  ///   - clamping: Optional array of clamping modes for each input dimension. If nil, no clamping is applied.
  ///
  /// - Returns: A `Value<Double>` which may be:
  ///   - `.value(_)` for successful interpolation
  ///   - `.offscaleLow(clamped:)` if inputs are below the range the table covers
  ///   - `.offscaleHigh(clamped:)` if inputs are above it
  ///   - `.notAvailable` if the inputs sit within the table's range but it carries no complete
  ///     set of corners around them — a hole in the chart rather than an edge of it
  ///
  ///   Where a clamping mode held an input at the edge of its range, the figure interpolated from
  ///   the held input is returned as the `clamped` payload of the corresponding offscale case, so
  ///   that a substituted figure is never mistaken for one the table covers.
  func value(for inputs: [Double], clamping: [Clamping]? = nil) -> Value<Double> {
    precondition(inputs.count == nInputs, "Input dimension mismatch")

    let clampingModes = clamping ?? Array(repeating: .none, count: nInputs)
    precondition(clampingModes.count == nInputs, "Clamping dimension mismatch")

    var clampedInputs: [Double] = [],
      heldEdge: ClampedEdge?
    for dim in 0..<nInputs {
      switch clampInput(inputs[dim], dimension: dim, mode: clampingModes[dim]) {
        case .offscale(.low): return .offscaleLow(clamped: nil)
        case .offscale(.high): return .offscaleHigh(clamped: nil)
        case .within(let value): clampedInputs.append(value)
        case .held(let value, let edge):
          clampedInputs.append(value)
          if heldEdge != .high { heldEdge = edge }
      }
    }

    let result = lookUp(clampedInputs)
    guard let heldEdge else { return result }
    return substituted(result, heldAt: heldEdge)
  }

  /// Resolves an input against one dimension's range, honouring the caller's clamping mode.
  /// Interpolates an output value for inputs named by what they are, in whatever order the
  /// table's columns hold them.
  ///
  /// A column that holds a single value, such as a correction printed for one weight only, gives
  /// that value's figure for every input, so it is held at it rather than reported offscale.
  ///
  /// - Parameters:
  ///   - inputs: A value for every input the table's columns hold; others are ignored.
  ///   - clamping: The clamping mode for every input.
  /// - Returns: The result ``value(for:clamping:)`` gives for the inputs in column order.
  func value(for inputs: [TableInput: Double], clamping: Clamping = .none) -> Value<Double> {
    value(for: singleValueColumnsHeld(inputs), clamping: Array(repeating: clamping, count: nInputs))
  }

  /// Interpolates an output value for named inputs, clamping only some of them.
  ///
  /// - Parameters:
  ///   - inputs: A value for every input the table's columns hold; others are ignored.
  ///   - clamping: The clamping mode for each input that has one; the rest are not clamped.
  /// - Returns: The result ``value(for:clamping:)`` gives for the inputs in column order.
  func value(for inputs: [TableInput: Double], clamping: [TableInput: Clamping]) -> Value<Double> {
    value(
      for: singleValueColumnsHeld(inputs),
      clamping: columns.map { column in column.flatMap { clamping[$0] } ?? .none }
    )
  }

  /// The values the table covers for an input, or `nil` if it has no column for it.
  func domain(of input: TableInput) -> ClosedRange<Double>? {
    columns.firstIndex(of: input).map { dimMin[$0]...dimMax[$0] }
  }

  /// The inputs in column order, with each column that holds a single value held at it.
  private func singleValueColumnsHeld(_ inputs: [TableInput: Double]) -> [Double] {
    positionalInputs(inputs).enumerated().map { dimension, input in
      dimMin[dimension] == dimMax[dimension] ? dimMin[dimension] : input
    }
  }

  private func positionalInputs(_ inputs: [TableInput: Double]) -> [Double] {
    precondition(columns.count == nInputs, "Table has no header naming its inputs")
    return columns.map { column in
      guard let column, let value = inputs[column] else {
        preconditionFailure("No input for column \(String(describing: column))")
      }
      return value
    }
  }

  private func clampInput(_ input: Double, dimension: Int, mode: Clamping) -> ClampOutcome {
    let minVal = dimMin[dimension],
      maxVal = dimMax[dimension]

    // Use a relative tolerance for floating-point comparisons based on the magnitude
    // of the bound value. This handles precision loss proportional to value size
    // (e.g., 31000.0 has less precision than 1.0). The factor 1e-9 provides ~6 orders
    // of magnitude margin above Double's ~1e-15 relative precision, accommodating
    // accumulated rounding from arithmetic operations while remaining far smaller
    // than any meaningful data resolution.
    let tolerance = Self.clampToleranceFactor * Swift.max(abs(minVal), abs(maxVal), 1.0)

    if input < minVal - tolerance {
      switch mode {
        case .none, .clampHigh: return .offscale(.low)
        case .clampLow, .clampBoth: return .held(minVal, .low)
      }
    }
    if input > maxVal + tolerance {
      switch mode {
        case .none, .clampLow: return .offscale(.high)
        case .clampHigh, .clampBoth: return .held(maxVal, .high)
      }
    }

    // Snap to bounds within tolerance, which absorbs floating-point error rather than
    // substituting a figure the table does not cover.
    return .within(Swift.min(Swift.max(input, minVal), maxVal))
  }

  /// Reads the table at inputs already known to lie within its range.
  private func lookUp(_ inputs: [Double]) -> Value<Double> {
    for row in data
    where (0..<nInputs).allSatisfy({ abs(row[$0] - inputs[$0]) <= Self.matchEpsilon }) {
      return .value(row.last!)
    }

    switch nInputs {
      case 1: return interpolate1D(input: inputs[0])
      case 2: return interpolate2D(inputs: inputs)
      case 3: return interpolate3D(inputs: inputs)
      default: return interpolateND(inputs: inputs)
    }
  }

  /// Marks a figure the table produced only because an input was held at the edge of its range.
  private func substituted(_ result: Value<Double>, heldAt edge: ClampedEdge) -> Value<Double> {
    switch edge {
      case .low: .offscaleLow(clamped: result.nominal)
      case .high: .offscaleHigh(clamped: result.nominal)
    }
  }

  private func interpolate1D(input: Double) -> Value<Double> {
    guard let (x0, x1) = bounds(forAxis: 0, value: input),
      let lowerValue = cornerValue(at: [x0]),
      let upperValue = cornerValue(at: [x1])
    else {
      return uncovered(input, amongst: sortedAxes[0])
    }

    if x0 == x1 {
      return .value(lowerValue)
    }

    let t = (input - x0) / (x1 - x0)
    return .value(lowerValue + t * (upperValue - lowerValue))
  }

  private func interpolate2D(inputs: [Double]) -> Value<Double> {
    // Find the x bounds from the sorted x axis.
    guard let (x0, x1) = bounds(forAxis: 0, value: inputs[0]) else {
      return uncovered(inputs[0], amongst: sortedAxes[0])
    }

    // Restrict the candidate y values to those present at the chosen x bounds.
    let yCandidates = innerCandidates(outer: [x0, x1], innerDim: 1)

    // Find valid y bounds where all 4 corners exist, preferring the tightest bracket.
    var bestY0 = -Double.infinity
    var bestY1 = Double.infinity
    var bestSpan = Double.infinity
    var foundValidBounds = false

    for i in 0..<yCandidates.count {
      for j in i..<yCandidates.count {
        let yLower = yCandidates[i]
        let yUpper = yCandidates[j]

        // Check if input y is within these bounds
        guard yLower <= inputs[1] && inputs[1] <= yUpper else { continue }

        // Check if all 4 corners exist
        let allCornersExist =
          cornerExists(at: [x0, yLower]) && cornerExists(at: [x1, yLower])
          && cornerExists(at: [x0, yUpper]) && cornerExists(at: [x1, yUpper])

        // If all corners exist, check if this is a better (tighter) bound
        if allCornersExist {
          let span = yUpper - yLower
          if span < bestSpan {
            bestY0 = yLower
            bestY1 = yUpper
            bestSpan = span
            foundValidBounds = true
          }
        }
      }
    }

    // No complete box anywhere along y: say which way the table ran out, or that it has a hole.
    guard foundValidBounds else { return uncovered(inputs[1], amongst: yCandidates) }
    let (y0, y1) = (bestY0, bestY1)

    // The search above established that all four corners exist, so a miss here would mean the
    // corner index disagreed with itself. Report it as no figure rather than extrapolating.
    guard let v00 = cornerValue(at: [x0, y0]),
      let v01 = cornerValue(at: [x0, y1]),
      let v10 = cornerValue(at: [x1, y0]),
      let v11 = cornerValue(at: [x1, y1])
    else {
      return .notAvailable
    }

    // Bilinear interpolation
    let tx = (x0 == x1) ? 0.0 : (inputs[0] - x0) / (x1 - x0)
    let ty = (y0 == y1) ? 0.0 : (inputs[1] - y0) / (y1 - y0)

    let v0 = v00 + tx * (v10 - v00)
    let v1 = v01 + tx * (v11 - v01)

    return .value(v0 + ty * (v1 - v0))
  }

  private func interpolate3D(inputs: [Double]) -> Value<Double> {
    guard let (x0, x1) = bounds(forAxis: 0, value: inputs[0]) else {
      return uncovered(inputs[0], amongst: sortedAxes[0])
    }

    let yCandidates = innerCandidates(outer: [x0, x1], innerDim: 1)
    guard let box = tightestBox(around: inputs, x0: x0, x1: x1, yCandidates: yCandidates) else {
      // No complete box anywhere. Whichever axis ran out first is the one to name; y is asked
      // about before z because z's candidates are drawn from the y bounds and would be empty.
      let yCoverage = uncovered(inputs[1], amongst: yCandidates)
      if yCoverage != .notAvailable { return yCoverage }
      return uncovered(
        inputs[2],
        amongst: innerCandidates(outerX: [x0, x1], outerY: yCandidates, innerDim: 2)
      )
    }
    let (y0, y1, z0, z1) = box

    // The search established that all eight corners exist.
    guard let c0 = cornerValue(at: [x0, y0, z0]),
      let c1 = cornerValue(at: [x1, y0, z0]),
      let c2 = cornerValue(at: [x0, y1, z0]),
      let c3 = cornerValue(at: [x1, y1, z0]),
      let c4 = cornerValue(at: [x0, y0, z1]),
      let c5 = cornerValue(at: [x1, y0, z1]),
      let c6 = cornerValue(at: [x0, y1, z1]),
      let c7 = cornerValue(at: [x1, y1, z1])
    else {
      return .notAvailable
    }

    // Trilinear interpolation
    let tx = (x0 == x1) ? 0.0 : (inputs[0] - x0) / (x1 - x0)
    let ty = (y0 == y1) ? 0.0 : (inputs[1] - y0) / (y1 - y0)
    let tz = (z0 == z1) ? 0.0 : (inputs[2] - z0) / (z1 - z0)

    // Interpolate along x
    let v00 = c0 + tx * (c1 - c0)
    let v01 = c2 + tx * (c3 - c2)
    let v10 = c4 + tx * (c5 - c4)
    let v11 = c6 + tx * (c7 - c6)

    // Interpolate along y
    let v0 = v00 + ty * (v01 - v00)
    let v1 = v10 + ty * (v11 - v10)

    // Interpolate along z
    return .value(v0 + tz * (v1 - v0))
  }

  /// Answers for a table of four or more input dimensions, which this type does not interpolate.
  ///
  /// Nothing about the inputs is offscale — the table simply holds no figure this type can read,
  /// so it reports none rather than naming an edge it never looked for.
  private func interpolateND(inputs _: [Double]) -> Value<Double> {
    return .notAvailable
  }

  /// Returns the minimum value in the specified input dimension.
  ///
  /// - Parameter dimension: The zero-based index of the input dimension (must be less than the input-column count).
  /// - Returns: The minimum value found in that dimension across all data rows.
  func min(dimension: Int) -> Double {
    precondition((0..<nInputs).contains(dimension), "Invalid dimension")
    return dimMin[dimension]
  }

  /// Returns the maximum value in the specified input dimension.
  ///
  /// - Parameter dimension: The zero-based index of the input dimension (must be less than the input-column count).
  /// - Returns: The maximum value found in that dimension across all data rows.
  func max(dimension: Int) -> Double {
    precondition((0..<nInputs).contains(dimension), "Invalid dimension")
    return dimMax[dimension]
  }

  /// Extracts the input values from a data row.
  ///
  /// - Parameter row: A data row containing N input values followed by 1 output value.
  /// - Returns: An array containing only the input values (all values except the last).
  func inputs(from row: [Double]) -> [Double] {
    precondition(row.count == nInputs + 1, "Invalid row format")
    return Array(row.prefix(nInputs))
  }

  /// Extracts the output value from a data row.
  ///
  /// - Parameter row: A data row containing N input values followed by 1 output value.
  /// - Returns: The output value (the last value in the row).
  func output(from row: [Double]) -> Double {
    precondition(row.count == nInputs + 1, "Invalid row format")
    return row.last!
  }

  /// Finds the bracketing axis values around `value` on the given input dimension.
  ///
  /// Bisects `sortedAxes[dim]` to find the largest axis value `<= value` (lower)
  /// and the smallest axis value `>= value` (upper). When `value` lies below the
  /// smallest or above the largest axis value, the corresponding bound is the
  /// infinite sentinel; callers test for that and report which side the value
  /// ran off rather than reading a corner that cannot exist.
  private func bounds(forAxis dim: Int, value: Double) -> (lower: Double, upper: Double)? {
    return bracket(in: sortedAxes[dim], value: value)
  }

  /// Finds the bracketing values around `value` within a sorted-ascending array.
  ///
  /// Returns the largest element `<= value` as the lower bound and the smallest
  /// element `>= value` as the upper bound, falling back to `-infinity` /
  /// `+infinity` when no element satisfies the corresponding inequality.
  private func bracket(in axis: [Double], value: Double) -> (lower: Double, upper: Double)? {
    var lower = -Double.infinity
    var upper = Double.infinity

    // Largest axis value <= value: rightmost element not exceeding value.
    var low = 0
    var high = axis.count
    while low < high {
      let mid = low + (high - low) / 2
      if axis[mid] <= value {
        lower = axis[mid]
        low = mid + 1
      } else {
        high = mid
      }
    }

    // Smallest axis value >= value: leftmost element not below value.
    low = 0
    high = axis.count
    while low < high {
      let mid = low + (high - low) / 2
      if axis[mid] >= value {
        upper = axis[mid]
        high = mid
      } else {
        low = mid + 1
      }
    }

    return (lower, upper)
  }

  /// Finds the tightest y and z bounds around `inputs` whose eight corners all exist.
  ///
  /// Both axes widen. Taking the adjacent pair on either one and only widening the other fails on
  /// a table that is ragged in the axis left alone: the narrower bracket has a corner missing at
  /// every value of the other, and there is a complete box one step out that never gets tried.
  /// The AFM tables are ragged in both — the temperature range narrows as altitude rises, and the
  /// altitudes tabulated vary by weight — so neither axis is the safe one to fix.
  ///
  /// y is the outer loop because z's candidates are drawn from whichever y bounds are chosen, and
  /// the tightest y is preferred over the tightest z: widening the axis nearer the reading changes
  /// the answer less.
  private func tightestBox(
    around inputs: [Double],
    x0: Double,
    x1: Double,
    yCandidates: [Double]
  ) -> (y0: Double, y1: Double, z0: Double, z1: Double)? {
    var best: (y0: Double, y1: Double, z0: Double, z1: Double)?
    var bestSpans = (y: Double.infinity, z: Double.infinity)

    for i in 0..<yCandidates.count {
      for j in i..<yCandidates.count {
        let yLower = yCandidates[i],
          yUpper = yCandidates[j]
        guard yLower <= inputs[1], inputs[1] <= yUpper else { continue }

        let ySpan = yUpper - yLower
        // A wider y can never beat a y already known to work, whatever its z.
        guard ySpan <= bestSpans.y else { continue }

        let zCandidates = innerCandidates(outerX: [x0, x1], outerY: [yLower, yUpper], innerDim: 2)
        for k in 0..<zCandidates.count {
          for l in k..<zCandidates.count {
            let zLower = zCandidates[k],
              zUpper = zCandidates[l]
            guard zLower <= inputs[2], inputs[2] <= zUpper else { continue }

            let zSpan = zUpper - zLower
            guard ySpan < bestSpans.y || zSpan < bestSpans.z else { continue }
            guard cornersExist(x0: x0, x1: x1, y0: yLower, y1: yUpper, z0: zLower, z1: zUpper)
            else { continue }

            best = (yLower, yUpper, zLower, zUpper)
            bestSpans = (ySpan, zSpan)
          }
        }
      }
    }

    return best
  }

  /// Reports whether every one of a box's eight corners has a row.
  private func cornersExist(
    x0: Double,
    x1: Double,
    y0: Double,
    y1: Double,
    z0: Double,
    z1: Double
  ) -> Bool {
    cornerExists(at: [x0, y0, z0]) && cornerExists(at: [x1, y0, z0])
      && cornerExists(at: [x0, y1, z0]) && cornerExists(at: [x1, y1, z0])
      && cornerExists(at: [x0, y0, z1]) && cornerExists(at: [x1, y0, z1])
      && cornerExists(at: [x0, y1, z1]) && cornerExists(at: [x1, y1, z1])
  }

  /// The refusal an input earns when the table carries no complete corner box around it.
  ///
  /// ``value(for:clamping:)`` has already resolved every input against the table's overall range
  /// before interpolation runs, so reaching here is never a miss on the whole table. It means the
  /// covered region is ragged at this point: where `axisValues` — sorted ascending — carries
  /// nothing on one side of the input, the input is offscale that way; where it carries values
  /// both sides and the box is still incomplete, the table has a hole in it and the honest answer
  /// is that it holds no figure. Neither case carries one, because there is none to hold.
  private func uncovered(_ input: Double, amongst axisValues: [Double]) -> Value<Double> {
    guard let lowest = axisValues.first, let highest = axisValues.last else { return .notAvailable }
    if input < lowest { return .offscaleLow(clamped: nil) }
    if input > highest { return .offscaleHigh(clamped: nil) }
    return .notAvailable
  }

  /// Returns the sorted-ascending inner-axis values present at the given outer-axis bounds.
  ///
  /// Mirrors the original restriction of candidate values to rows whose leading
  /// input column matches one of the chosen outer bounds.
  private func innerCandidates(outer: [Double], innerDim: Int) -> [Double] {
    var values = Set<Double>()
    for row in data where outer.contains(row[0]) {
      values.insert(row[innerDim])
    }
    return values.sorted()
  }

  /// Returns the sorted-ascending inner-axis values present at the given x and y bounds.
  private func innerCandidates(outerX: [Double], outerY: [Double], innerDim: Int) -> [Double] {
    var values = Set<Double>()
    for row in data where outerX.contains(row[0]) && outerY.contains(row[1]) {
      values.insert(row[innerDim])
    }
    return values.sorted()
  }

  /// Looks up the output value stored at an exact grid coordinate.
  private func cornerValue(at coordinates: [Double]) -> Double? {
    return cornerIndex[CornerKey(coordinates: coordinates)]
  }

  /// Reports whether a row exists at an exact grid coordinate.
  private func cornerExists(at coordinates: [Double]) -> Bool {
    return cornerIndex[CornerKey(coordinates: coordinates)] != nil
  }

  /// An exact grid coordinate keying a row's output value in ``cornerIndex``.
  ///
  /// Coordinates are taken verbatim from the table's data columns, so the stored
  /// `Double` bit patterns are identical to the axis values used for lookups and
  /// equality is exact — reproducing the original string-equality corner test.
  private struct CornerKey: Hashable, Sendable {
    let coordinates: [Double]
  }

  /// Errors that can occur during data table operations.
  enum Errors: LocalizedError {
    /// The file data could not be decoded as UTF-8.
    case badEncoding

    var errorDescription: String? {
      String(
        localized: "Data table couldn’t be loaded.",
        bundle: .module,
        comment: "Error description for a performance data table that could not be read."
      )
    }

    var failureReason: String? {
      switch self {
        case .badEncoding:
          String(
            localized: "The file data could not be decoded as UTF-8.",
            bundle: .module,
            comment: "Failure reason for a performance data table that is not UTF-8 text."
          )
      }
    }
  }

  /// Clamping modes for input dimensions during interpolation.
  ///
  /// Clamping controls how out-of-bounds input values are handled. A clamped input still yields a
  /// figure, but that figure comes back as the `clamped` payload of an offscale ``Value`` rather
  /// than as a definite one, because the table never covered the input that was asked for.
  enum Clamping: Sendable {
    /// No clamping - return offscale values if inputs are outside the table's range.
    case none
    /// Clamp only the lower bound - inputs below minimum are held at the minimum.
    case clampLow
    /// Clamp only the upper bound - inputs above maximum are held at the maximum.
    case clampHigh
    /// Clamp both bounds - inputs are held within the [min, max] range.
    case clampBoth
  }

  /// The edge of a dimension's range at which an out-of-range input was held.
  private enum ClampedEdge {
    case low
    case high
  }

  /// What resolving one input against one dimension's range produced.
  private enum ClampOutcome {
    /// The input lies within the range, snapped to absorb floating-point error.
    case within(Double)
    /// The input lies outside the range and was held at the given edge.
    case held(Double, ClampedEdge)
    /// The input lies outside the range and the caller asked for no clamping there.
    case offscale(ClampedEdge)
  }
}
