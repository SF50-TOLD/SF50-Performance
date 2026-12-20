/// A table's entry in its package's `residuals.json`: how far its equation lies from its printed cells.
///
/// Data-Extraction's `docs/data-package.md` specifies the file under "Residuals".
struct Residual: Decodable, Sendable {
  let overallRMSE: Double
  let maxUnderprediction: Double
  let maxOverprediction: Double
  let bins: [String: [Bin]]

  /// For a yes-or-no table's equation, how many printed cells it answers wrongly.
  let misclassified: Int?

  private static func bin(_ bins: [Bin], _ value: Double) -> Bin? {
    if let index = bins.indices.first(where: {
      bins[$0].contains(value, isLast: $0 == bins.count - 1)
    }) {
      return bins[index]
    }
    if let first = bins.first, first.range.count == 2, value < first.range[0] { return first }
    if let last = bins.last, last.range.count == 2, value > last.range[1] { return last }
    return nil
  }

  /// The equation's typical error at `values`: the largest RMSE of the bins they fall in, a value
  /// beyond an input's bins falling in the nearest, or the overall RMSE when they fall in none.
  func rmse(at values: [String: Double]) -> Double {
    let matched = bins.compactMap { name, bins in values[name].flatMap { Self.bin(bins, $0) } }
    return matched.map(\.rmse).max() ?? overallRMSE
  }

  /// One range of an input's values and the equation's error within it.
  struct Bin: Decodable, Sendable {
    let range: [Double]
    let rmse: Double

    /// Whether a value falls in the bin: at or above its low end and below its high end, or at the
    /// high end of the last bin.
    func contains(_ value: Double, isLast: Bool) -> Bool {
      guard range.count == 2 else { return false }
      return range[0] <= value && (value < range[1] || (isLast && value == range[1]))
    }
  }

  enum CodingKeys: String, CodingKey {
    case bins, misclassified
    case overallRMSE = "overall_rmse"
    case maxUnderprediction = "max_underprediction"
    case maxOverprediction = "max_overprediction"
  }
}
