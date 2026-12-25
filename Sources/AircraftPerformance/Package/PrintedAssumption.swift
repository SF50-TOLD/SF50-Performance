public import Foundation

/// Something a manual says about what its printed figures assume, such as a reserve or the fuel to
/// climb.
///
/// Show it beside the figure. An amount is already allowed for, so don't allow for it again. An
/// assumption with neither ``value`` nor ``text`` only names what the manual speaks of on the
/// table's page, which may say that the figures leave it out.
public struct PrintedAssumption: Sendable, Hashable {
  /// What it is about, such as `reserve`.
  public let name: String

  /// The manual's wording, or nil where the package is published without it.
  public let text: String?

  /// The amount, or nil where the manual gives none.
  public let value: Double?

  /// The amount's unit; nil without a ``value``.
  public let unit: PackageUnit?

  /// The amount in its unit; nil without a ``value`` or for a unit with no dimension.
  public var measurement: Measurement<Dimension>? {
    guard let value, let dimension = unit?.dimension else { return nil }
    return Measurement(value: value, unit: dimension)
  }
}

extension PrintedAssumption {
  init(_ entry: Manifest.Table.Assumption) {
    self.init(
      name: entry.name,
      text: entry.text,
      value: entry.value,
      unit: entry.unit.map(PackageUnit.init(rawValue:))
    )
  }
}

extension PerformancePackage {
  /// What the tables of these keys already allow for, each thing once, in the tables' order.
  func assumptions(among keys: Set<String>) -> [PrintedAssumption] {
    tables.filter { keys.contains($0.key) }
      .flatMap(\.assumptions)
      .reduce(into: []) { found, assumption in
        if !found.contains(assumption) { found.append(assumption) }
      }
  }
}
