import Foundation

/// The obstacle a table's distance is measured over.
enum TableScreen: Sendable, Equatable {
  /// A height the manual fixes.
  case height(Measurement<UnitLength>)

  /// The height the table takes as an input, in the unit it takes it in.
  case input(variable: String, unit: UnitLength)

  /// The screen a table declares, which gives a height or names an input, not both.
  init(_ entry: Manifest.Table.Obstacle, of table: String) throws(Refusal) {
    guard let unit = PackageUnit(rawValue: entry.unit).dimension as? UnitLength else {
      throw Refusal(.invalidPackage, "\(table) measures its obstacle in \(entry.unit)")
    }
    switch (entry.height, entry.input) {
      case (let height?, nil): self = .height(Measurement(value: height, unit: unit))
      case (nil, let input?): self = .input(variable: input, unit: unit)
      default:
        throw Refusal(
          .invalidPackage,
          "\(table) gives its obstacle neither a height nor an input, or both"
        )
    }
  }
}

extension PerformancePackage {
  /// The least height the tables of these keys fix for their obstacle, or nil where none fixes one.
  func screenHeight(among keys: Set<String>) -> Measurement<UnitLength>? {
    tables.lazy.filter { keys.contains($0.key) }
      .compactMap { table in
        if case .height(let height) = table.screen { height } else { nil }
      }
      .min()
  }
}
