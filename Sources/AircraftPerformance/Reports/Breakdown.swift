import Foundation

/// How a report's value was arrived at.
public struct Breakdown: Sendable, Hashable {
  /// The value before any adjustment.
  public let base: Double

  /// The unit of ``base`` and of the adjustments to the value itself.
  public let unit: PackageUnit?

  /// The adjustments to the value: the package's, then the policies'.
  public let adjustments: [PerformanceAdjustment]

  /// The adjustments to what the value was computed from.
  public let components: [PerformanceAdjustment]

  /// A breakdown of steps already known, as a preview or a test shows one.
  public init(
    base: Double,
    unit: PackageUnit?,
    adjustments: [PerformanceAdjustment],
    components: [PerformanceAdjustment] = []
  ) {
    self.base = base
    self.unit = unit
    self.adjustments = adjustments
    self.components = components
  }
}

/// One step of a breakdown.
public struct PerformanceAdjustment: Sendable, Hashable {
  /// What the step is for.
  public let kind: Kind

  /// The identity it adjusts.
  public let identity: Identity

  /// The package's name for the step, or the policy's.
  public let name: String

  /// The step in words.
  public let label: String

  /// The value before the step.
  public let before: Double

  /// The value after it.
  public let after: Double

  /// What the step multiplied the value by; nil where the value before is zero.
  public var multiplier: Double? { before == 0 ? nil : after / before }

  /// A step of a ``Breakdown``.
  ///
  /// - Parameters:
  ///   - kind: What the step is for.
  ///   - identity: The identity it adjusts.
  ///   - name: The package's name for the step, or the policy's.
  ///   - label: The step in words.
  ///   - before: The value before the step.
  ///   - after: The value after it.
  public init(
    kind: Kind,
    identity: Identity,
    name: String,
    label: String,
    before: Double,
    after: Double
  ) {
    self.kind = kind
    self.identity = identity
    self.name = name
    self.label = label
    self.before = before
    self.after = after
  }

  /// What an adjustment is for.
  public enum Kind: String, Sendable, CaseIterable {
    /// The wind from ahead.
    case headwind
    /// The wind from behind.
    case tailwind
    /// A runway that rises.
    case uphillSlope = "uphill_slope"
    /// A runway that falls.
    case downhillSlope = "downhill_slope"
    /// An unpaved runway, such as dry grass.
    case unpavedSurface = "unpaved_surface"
    /// An unpaved runway that is wet or contaminated.
    case wetUnpavedSurface = "wet_unpaved_surface"
    /// What covers a paved runway: water, slush, snow or ice, or its condition code.
    case contamination
    /// The air conditioner's setting.
    case airConditioner = "air_conditioner"
    /// A climb gradient derived from a rate of climb.
    case gradientFromRate = "gradient_from_rate"
    /// The speed flown above the reference speed.
    case VREFAdditive = "vref_additive"
    /// The operator's safety factor.
    case safetyFactor = "safety_factor"
    /// Any other correction or combination of the package's.
    case other
  }
}

extension Breakdown {
  /// The breakdown of a value: a package's figure with the policies' steps, or for a derived one,
  /// what its operands were computed from.
  init(
    of identity: Identity,
    figure: Figure?,
    operands: [Figure],
    policies: [PolicyStep],
    value: Double,
    unit: PackageUnit?,
    context: ReportContext
  ) {
    let contributions = (figure.map { [$0] } ?? operands).flatMap(\.contributions)
    let own = contributions.filter { $0.identity == identity && $0.input == nil }
    let derivedBase = policies.first { $0.kind == .gradientFromRate }?.after
    base = own.first?.before ?? derivedBase ?? figure?.value ?? value
    self.unit = unit
    adjustments =
      own.compactMap(context.adjustment)
      + policies.map { PerformanceAdjustment($0, of: identity) }
    components = contributions.filter { !own.contains($0) }.compactMap(context.adjustment)
  }
}

extension PerformanceAdjustment {
  init(_ step: PolicyStep, of identity: Identity) {
    let kind: Kind =
      switch step.kind {
        case .gradientFromRate: .gradientFromRate
        case .VREFAdditive: .VREFAdditive
        case .safetyFactor: .safetyFactor
      }
    self.init(
      kind: kind,
      identity: identity,
      name: step.kind.rawValue,
      label: step.kind.label,
      before: step.before,
      after: step.after
    )
  }
}

extension PolicyStep.Kind {
  fileprivate var label: String {
    switch self {
      case .gradientFromRate:
        String(
          localized: "Gradient from rate of climb",
          bundle: .module,
          comment: "A performance adjustment: a climb gradient derived from a rate of climb."
        )
      case .VREFAdditive:
        String(
          localized: "Approach speed additive",
          bundle: .module,
          comment: "A performance adjustment for flying above the reference speed."
        )
      case .safetyFactor:
        String(
          localized: "Safety factor",
          bundle: .module,
          comment: "A performance adjustment: the operator's safety factor."
        )
    }
  }
}
