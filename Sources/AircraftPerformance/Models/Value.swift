public import Foundation

/// A value that may be definite, uncertain, or in an error state.
///
/// ## Overview
///
/// A figure read from equations fitted to a manual's tables is uncertain by how far those equations
/// lie from the printed values, and more the further beyond the tables they are read. A value holds
/// the figure with that uncertainty, or says why there is no figure.
public enum Value<T> {
  /// A value given without an uncertainty: one interpolated between printed values, or one read by
  /// equation whose uncertainty can't be found.
  case value(T)

  /**
   * A value with an associated uncertainty range.
   *
   * The uncertainty is one standard deviation (σ) in the value's unit. It is an estimate to show
   * beside the value, not a bound on it: about a third of true values lie outside it, and some lie
   * far outside. The errors aren't normally distributed, so twice the uncertainty holds fewer than
   * the 95% of true values it would if they were. No limit or runway check allows for it.
   */
  case valueWithUncertainty(T, uncertainty: T)

  /// The figure can't be computed as asked: a choice or an input is missing, the choices contradict
  /// each other, or the data can't be used.
  case invalid

  /// The manual gives no figure for what was asked.
  case notAvailable

  /// The operation isn't allowed. No report of this library gives it: a figure beyond an operating
  /// limit is still given, with a ``PerformanceNote``.
  case notAuthorized

  /**
   * An input lies above the data, or where a table prints nothing.
   *
   * `clamped` is a figure read at the edge of the data instead, or nil where there is none. A
   * ``ReportFigure`` always has nil: one read at the edge is given as a value, with a note.
   */
  case offscaleHigh(clamped: T?)

  /**
   * An input lies below the data.
   *
   * `clamped` is a figure read at the edge of the data instead, or nil where there is none. A
   * ``ReportFigure`` always has nil: one read at the edge is given as a value, with a note.
   */
  case offscaleLow(clamped: T?)

  /**
   * Transforms the value using the provided closure.
   *
   * - Parameter transform: A closure that transforms the wrapped value.
   * - Returns: A new ``Value`` with the transformed type.
   * - Note: An arbitrary transform cannot carry an uncertainty into another type, so this method
   *   cannot be called on ``valueWithUncertainty(_:uncertainty:)``. Use the two-parameter version,
   *   or the floating-point overload, which propagates the uncertainty.
   */
  public func map<U>(_ transform: (T) throws -> U) rethrows -> Value<U> {
    switch self {
      case .value(let v):
        try .value(transform(v))
      case .valueWithUncertainty:
        fatalError("Cannot call 1-arity .map on .valueWithUncertainty")
      case .invalid: .invalid
      case .notAvailable: .notAvailable
      case .notAuthorized: .notAuthorized
      case .offscaleHigh(let clamped): try .offscaleHigh(clamped: clamped.map(transform))
      case .offscaleLow(let clamped): try .offscaleLow(clamped: clamped.map(transform))
    }
  }

  /**
   * Transforms the value using a closure that returns a ``Value``.
   *
   * - Parameter transform: A closure that transforms the wrapped value into a new ``Value``.
   * - Returns: The result of applying the transform to the wrapped value.
   */
  public func flatMap<U>(_ transform: (T) throws -> Value<U>) rethrows -> Value<U> {
    switch self {
      case .value(let v):
        try transform(v)
      case .valueWithUncertainty(let v, _):
        try transform(v)
      case .invalid: .invalid
      case .notAvailable: .notAvailable
      case .notAuthorized: .notAuthorized
      case .offscaleHigh(let clamped):
        try .offscaleHigh(clamped: clamped.flatMap { try transform($0).nominalOrClamped })
      case .offscaleLow(let clamped):
        try .offscaleLow(clamped: clamped.flatMap { try transform($0).nominalOrClamped })
    }
  }

  /**
   * Transforms both the value and its uncertainty using the provided closure.
   *
   * - Parameter transform: A closure that transforms both the value and optional uncertainty.
   * - Returns: A new ``Value`` with the transformed type and uncertainty.
   * - Note: The transform must return an uncertainty when the value has one.
   */
  public func map<U>(_ transform: (T, T?) throws -> (U, U?)) rethrows -> Value<U> {
    switch self {
      case .value(let v):
        return try .value(transform(v, nil).0)
      case .valueWithUncertainty(let v, let uncertainty):
        let (tv, tu) = try transform(v, uncertainty)
        guard let tu else {
          fatalError("Must return uncertainty when calling .map with .valueWithUncertainty")
        }
        return .valueWithUncertainty(tv, uncertainty: tu)
      case .invalid: return .invalid
      case .notAvailable: return .notAvailable
      case .notAuthorized: return .notAuthorized
      case .offscaleHigh(let clamped):
        return try .offscaleHigh(clamped: clamped.map { try transform($0, nil).0 })
      case .offscaleLow(let clamped):
        return try .offscaleLow(clamped: clamped.map { try transform($0, nil).0 })
    }
  }
}

extension Value where T: FloatingPoint {
  /**
   * Transforms a numeric value, carrying its uncertainty through the transform.
   *
   * The uncertainty is propagated by central difference: half the spread between the transform
   * evaluated one standard deviation either side of the value.
   *
   * - Parameter transform: A closure that transforms the wrapped value.
   * - Returns: The transformed ``Value``.
   */
  public func map(_ transform: (T) throws -> T) rethrows -> Value<T> {
    switch self {
      case .value(let v):
        return try .value(transform(v))
      case .valueWithUncertainty(let v, let uncertainty):
        let spread = try transform(v + uncertainty) - transform(v - uncertainty)
        return try .valueWithUncertainty(transform(v), uncertainty: abs(spread) / 2)
      case .invalid: return .invalid
      case .notAvailable: return .notAvailable
      case .notAuthorized: return .notAuthorized
      case .offscaleHigh(let clamped): return try .offscaleHigh(clamped: clamped.map(transform))
      case .offscaleLow(let clamped): return try .offscaleLow(clamped: clamped.map(transform))
    }
  }
}

extension Value: Sendable where T: Sendable {}
extension Value: Equatable where T: Equatable {}

extension Value where T: FloatingPoint, T: Comparable {
  /// Multiplies two values, propagating uncertainty through quadrature.
  static func *= (lhs: inout Value<T>, rhs: Value<T>) {
    let left = lhs
    lhs =
      switch (left, rhs) {
        case (.value(let lv), .value(let rv)):
          .value(lv * rv)
        case (.value(let lv), .valueWithUncertainty(let rv, uncertainty: let ru)):
          .valueWithUncertainty(
            lv * rv,
            uncertainty: addUncertainties(leftValue: lv, rightUncertainty: ru)
          )
        case (.valueWithUncertainty(let lv, uncertainty: let lu), .value(let rv)):
          .valueWithUncertainty(
            lv * rv,
            uncertainty: addUncertainties(leftUncertainty: lu, rightValue: rv)
          )
        case (
          .valueWithUncertainty(let lv, uncertainty: let lu),
          .valueWithUncertainty(let rv, uncertainty: let ru)
        ):
          .valueWithUncertainty(
            lv * rv,
            uncertainty: addUncertainties(
              leftValue: lv,
              leftUncertainty: lu,
              rightValue: rv,
              rightUncertainty: ru
            )
          )
        default: refusal(left, rhs, combining: { $0 * $1 })
      }
  }

  /// Multiplies a value by a scalar, scaling uncertainty proportionally.
  static func *= (lhs: inout Value<T>, rhs: T) {
    lhs = lhs.map { value, uncertainty in
      (value * rhs, uncertainty.map { $0 * abs(rhs) })
    }
  }

  /// Multiplies a value by a scalar, scaling uncertainty proportionally.
  static func * (lhs: Value<T>, rhs: T) -> Value<T> {
    lhs.map { value, uncertainty in
      (value * rhs, uncertainty.map { $0 * abs(rhs) })
    }
  }

  /// Adds two values, propagating uncertainty through quadrature (RSS).
  static func += (lhs: inout Value<T>, rhs: Value<T>) {
    let left = lhs
    lhs =
      switch (left, rhs) {
        case (.value(let lv), .value(let rv)):
          .value(lv + rv)
        case (.value(let lv), .valueWithUncertainty(let rv, uncertainty: let ru)):
          .valueWithUncertainty(lv + rv, uncertainty: ru)
        case (.valueWithUncertainty(let lv, uncertainty: let lu), .value(let rv)):
          .valueWithUncertainty(lv + rv, uncertainty: lu)
        case (
          .valueWithUncertainty(let lv, uncertainty: let lu),
          .valueWithUncertainty(let rv, uncertainty: let ru)
        ):
          .valueWithUncertainty(lv + rv, uncertainty: addUncertaintiesRSS(lu, ru))
        default: refusal(left, rhs, combining: { $0 + $1 })
      }
  }

  /// Adds a scalar to a value, preserving uncertainty.
  static func += (lhs: inout Value<T>, rhs: T) {
    lhs = lhs.map { value, uncertainty in
      (value + rhs, uncertainty)
    }
  }

  /// Adds a value and a scalar, preserving uncertainty.
  static func + (lhs: Value<T>, rhs: T) -> Value<T> {
    lhs.map { value, uncertainty in
      (value + rhs, uncertainty)
    }
  }

  /// Subtracts two values, propagating uncertainty through quadrature (RSS).
  static func -= (lhs: inout Value<T>, rhs: Value<T>) {
    let left = lhs
    lhs =
      switch (left, rhs) {
        case (.value(let lv), .value(let rv)):
          .value(lv - rv)
        case (.value(let lv), .valueWithUncertainty(let rv, uncertainty: let ru)):
          .valueWithUncertainty(lv - rv, uncertainty: ru)
        case (.valueWithUncertainty(let lv, uncertainty: let lu), .value(let rv)):
          .valueWithUncertainty(lv - rv, uncertainty: lu)
        case (
          .valueWithUncertainty(let lv, uncertainty: let lu),
          .valueWithUncertainty(let rv, uncertainty: let ru)
        ):
          .valueWithUncertainty(lv - rv, uncertainty: addUncertaintiesRSS(lu, ru))
        default: refusal(left, rhs, combining: { $0 - $1 })
      }
  }

  /// Subtracts a scalar from a value, preserving uncertainty.
  static func -= (lhs: inout Value<T>, rhs: T) {
    lhs = lhs.map { value, uncertainty in
      (value - rhs, uncertainty)
    }
  }

  /// Subtracts a scalar from a value, preserving uncertainty.
  static func - (lhs: Value<T>, rhs: T) -> Value<T> {
    lhs.map { value, uncertainty in
      (value - rhs, uncertainty)
    }
  }

  /// Subtracts two values, propagating uncertainty through quadrature (RSS).
  public static func - (lhs: Value<T>, rhs: Value<T>) -> Value<T> {
    var result = lhs
    result -= rhs
    return result
  }

  /// Adds two values, propagating uncertainty through quadrature (RSS).
  static func + (lhs: Value<T>, rhs: Value<T>) -> Value<T> {
    var result = lhs
    result += rhs
    return result
  }

  // MARK: - Refusal Propagation

  /**
   * The refusal that wins when an operand is not a definite value.
   *
   * A substituted figure survives the arithmetic: a base distance the model clamped, scaled by a
   * wind factor, is still that clamped distance scaled by the wind factor, and still says so.
   * The figure is dropped as soon as either side has none to offer.
   *
   * - Parameters:
   *   - lhs: The left operand, at least one of which must be a refusal.
   *   - rhs: The right operand.
   *   - combine: The operation being propagated.
   * - Returns: The winning refusal, carrying the combined substituted figure where there is one.
   */
  private static func refusal(
    _ lhs: Value<T>,
    _ rhs: Value<T>,
    combining combine: (T, T) -> T
  ) -> Value<T> {
    var substituted: T? {
      guard let left = lhs.nominalOrClamped, let right = rhs.nominalOrClamped else { return nil }
      return combine(left, right)
    }

    switch (lhs, rhs) {
      case (.invalid, _), (_, .invalid): return .invalid
      case (.notAuthorized, _), (_, .notAuthorized): return .notAuthorized
      case (.notAvailable, _), (_, .notAvailable): return .notAvailable
      case (.offscaleHigh, _), (_, .offscaleHigh): return .offscaleHigh(clamped: substituted)
      case (.offscaleLow, _), (_, .offscaleLow): return .offscaleLow(clamped: substituted)
      default: preconditionFailure("Neither operand is a refusal")
    }
  }

  // MARK: - Uncertainty Helpers

  /// RSS (root sum of squares) combination for additive uncertainty propagation.
  private static func addUncertaintiesRSS(_ a: T, _ b: T) -> T {
    (a * a + b * b).squareRoot()
  }

  private static func addUncertainties(leftValue: T, rightUncertainty: T) -> T {
    abs(leftValue) * rightUncertainty
  }

  private static func addUncertainties(leftUncertainty: T, rightValue: T) -> T {
    abs(rightValue) * leftUncertainty
  }

  private static func addUncertainties(
    leftValue: T,
    leftUncertainty: T,
    rightValue: T,
    rightUncertainty: T
  ) -> T {
    // For multiplication, relative uncertainties add in quadrature
    // uncertainty = sqrt((lu/lv)^2 + (ru/rv)^2) * (lv * rv)
    let leftRelative = leftUncertainty / leftValue,
      rightRelative = rightUncertainty / rightValue,
      relativeUncertainty = (leftRelative * leftRelative + rightRelative * rightRelative)
        .squareRoot()
    return relativeUncertainty * leftValue * rightValue
  }
}

extension Value where T == Double {
  /// Converts a dimensionless double value to a `Measurement` value.
  public func toMeasurement<U: Dimension>(_ unit: U) -> Value<Measurement<U>> {
    self.map { value, uncertainty in
      (
        Measurement(value: value, unit: unit),
        uncertainty.map { Measurement(value: $0, unit: unit) }
      )
    }
  }
}

extension Value {

  /// The nominal value, ignoring uncertainty and error states.
  public var nominal: T? {
    switch self {
      case .value(let v), .valueWithUncertainty(let v, _): v
      default: nil
    }
  }

  /**
   * The nominal value, or the figure substituted for it where the model held an out-of-range
   * input at the edge of its data.
   *
   * Use this where a substituted figure is an acceptable answer and the caller states as much;
   * use ``nominal`` where only a figure the model stands behind will do.
   */
  public var nominalOrClamped: T? {
    switch self {
      case .value(let v), .valueWithUncertainty(let v, _): v
      case .offscaleHigh(let clamped), .offscaleLow(let clamped): clamped
      default: nil
    }
  }

  /// Whether the input fell below the range the model covers, whether or not it substituted a figure.
  public var isOffscaleLow: Bool {
    if case .offscaleLow = self { true } else { false }
  }

  /// Whether the input rose above the range the model covers, whether or not it substituted a figure.
  public var isOffscaleHigh: Bool {
    if case .offscaleHigh = self { true } else { false }
  }
}

extension Value where T == Double {
  /// Confidence level threshold for 1σ (68% of normal distribution).
  private static var oneSigmaConfidence: Double { 0.68 }

  /// Confidence level threshold for 2σ (95% of normal distribution).
  private static var twoSigmaConfidence: Double { 0.95 }

  /// z-score multiplier for 95% confidence interval.
  private static var zScore95: Double { 1.96 }

  /// z-score multiplier for 99% confidence interval.
  private static var zScore99: Double { 2.58 }

  /// Check if a value falls within the uncertainty bounds at the specified confidence level, taking
  /// the error as normally distributed.
  /// - Parameters:
  ///   - value: The value to test
  ///   - confidenceLevel: The confidence level (0.68 for 1σ, 0.95 for 2σ, etc.)
  /// - Returns: True if the value is within the confidence interval
  func contains(_ value: Double, confidenceLevel: Double = oneSigmaConfidence) -> Bool {
    switch self {
      case .value(let v):
        return value == v
      case .valueWithUncertainty(let centerValue, let uncertainty):
        let multiplier =
          if confidenceLevel <= Self.oneSigmaConfidence {
            uncertainty  // 1σ
          } else if confidenceLevel <= Self.twoSigmaConfidence {
            uncertainty * Self.zScore95
          } else {
            uncertainty * Self.zScore99
          }

        let lowerBound = centerValue - multiplier,
          upperBound = centerValue + multiplier
        return value >= lowerBound && value <= upperBound
      case .invalid: return false
      case .notAvailable: return false
      case .notAuthorized: return false
      case .offscaleHigh: return false
      case .offscaleLow: return false
    }
  }
}
