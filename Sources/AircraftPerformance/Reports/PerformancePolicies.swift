public import Foundation

/// What an operator adds to the manual's figures.
public struct PerformancePolicies: Sendable, Hashable {
  /// The factor lengths on a dry or wet runway are multiplied by.
  public var safetyFactorDry: Double

  /// The factor lengths on a contaminated runway, and dry lengths standing in for a condition the
  /// package gives nothing for, are multiplied by.
  public var safetyFactorContaminated: Double

  /// What is flown above the reference speed, which lengthens a landing.
  public var VREFAdditive: Measurement<UnitSpeed>

  /// Whether a climb gradient the package doesn't give is derived from its rate of climb.
  public var derivesGradientFromRate: Bool

  /// Policies that by default add nothing to the manual's figures.
  public init(
    safetyFactorDry: Double = 1,
    safetyFactorContaminated: Double = 1,
    VREFAdditive: Measurement<UnitSpeed> = .init(value: 0, unit: .knots),
    derivesGradientFromRate: Bool = true
  ) {
    self.safetyFactorDry = safetyFactorDry
    self.safetyFactorContaminated = safetyFactorContaminated
    self.VREFAdditive = VREFAdditive
    self.derivesGradientFromRate = derivesGradientFromRate
  }

  /// The factor a length takes, or nil for one that already carries its margin, as those a runway
  /// condition code gives do.
  ///
  /// A wet runway the package has data for takes the dry factor. A dry length standing in for a
  /// condition takes the contaminated one.
  func safetyFactor(
    readsConditionCode: Bool,
    isMarked: Bool,
    contamination: Contamination?
  ) -> Double? {
    if readsConditionCode { return nil }
    if isMarked { return safetyFactorContaminated }
    return switch contamination {
      case nil, .wetRunway, .rwyCC(6): safetyFactorDry
      case .waterOrSlush, .slushOrWetSnow, .drySnow, .compactSnow, .rwyCC: safetyFactorContaminated
    }
  }
}
