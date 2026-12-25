import Foundation
import RealModule

/// A table's entry in its package's `residuals.json`: how far its equation lies from its printed
/// cells, and how that error grows beyond them.
///
/// Data-Extraction's `docs/data-package.md` specifies the file under "Residuals", and an equation's
/// uncertainty under "How uncertain an equation is".
struct Residual: Decodable, Sendable {
  let overallRMSE: Double
  let maxUnderprediction: Double
  let maxOverprediction: Double
  let bins: [String: [Bin]]

  /// The least and greatest printed value of each input.
  let domain: [String: [Double]]?

  /// How the error grows along each input the equation is read beyond.
  let growth: [String: Growth]?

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

  /// The equation's typical error at the printed cells near `values`: the largest RMSE of the bins
  /// they fall in, a value beyond an input's bins falling in the nearest, or the overall RMSE when
  /// they fall in none.
  func printedError(at values: [String: Double]) -> Double {
    let matched = bins.compactMap { name, bins in values[name].flatMap { Self.bin(bins, $0) } }
    return matched.map(\.rmse).max() ?? overallRMSE
  }

  /// The equation's uncertainty where it is read, as one standard deviation: its error at the
  /// printed cells and, in quadrature, what that grows by along each input beyond the row read.
  ///
  /// - Parameters:
  ///   - point: The value of each of the table's inputs that the equation is read at.
  ///   - edge: The nearest point to it within the printed cells.
  ///   - inputs: The names of those inputs, in the same order.
  ///   - exponent: The power of distance the error grows with, or nil where the package gives none.
  func uncertainty(
    at point: [Double],
    edge: [Double],
    of inputs: [String],
    exponent: Double?
  ) -> Double {
    let printed = printedError(at: Dictionary(uniqueKeysWithValues: zip(inputs, point)))
    guard let exponent else { return printed }
    return inputs.indices
      .map { growth(along: inputs[$0], from: edge[$0], to: point[$0], exponent: exponent) }
      .reduce(printed) { .hypot($0, $1) }
  }

  private func growth(along input: String, from edge: Double, to x: Double, exponent: Double)
    -> Double
  {
    guard x != edge, let growth = growth?[input], let span = span(of: input), span > 0 else {
      return 0
    }
    return (x < edge ? growth.below : growth.above) * pow(abs(x - edge) / span, exponent)
  }

  private func span(of input: String) -> Double? {
    guard let values = domain?[input], let least = values.min(), let greatest = values.max() else {
      return nil
    }
    return greatest - least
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

  /// What an equation's error grows by one span of an input beyond the row read, on each side.
  struct Growth: Decodable, Sendable {
    let below: Double
    let above: Double

    init(from decoder: any Decoder) throws {
      var sides = try decoder.unkeyedContainer()
      below = try sides.decode(Double.self)
      above = try sides.decode(Double.self)
      guard sides.isAtEnd, below >= 0, above >= 0 else {
        throw DecodingError.dataCorruptedError(
          in: sides,
          debugDescription: "A growth isn't two numbers that are zero or more"
        )
      }
    }
  }

  enum CodingKeys: String, CodingKey {
    case bins, domain, growth, misclassified
    case overallRMSE = "overall_rmse"
    case maxUnderprediction = "max_underprediction"
    case maxOverprediction = "max_overprediction"
  }
}
