/// A declaration that may be for the calculations of one reader alone.
protocol ReaderBound {
  /// The one reader whose calculations it applies to, or nil for both.
  var reader: TableReader? { get }
}

extension ReaderBound {
  /// Whether it applies to a reader's calculations, or with none named, to those of either.
  func isFor(_ other: TableReader?) -> Bool {
    guard let reader, let other else { return true }
    return reader == other
  }
}

extension TableReader {
  static func decoding(_ rawValue: String) throws(Refusal) -> Self {
    switch rawValue {
      case "table": .lookup
      case "equation": .equation
      default:
        throw Refusal(.invalidPackage, "Unknown reader \(rawValue.debugDescription)")
    }
  }
}

extension TableReaderPreference {
  /// The one reader that can give a figure, or nil where either can.
  var onlyReader: TableReader? {
    switch self {
      case .lookup: .lookup
      case .preferEquation: nil
      case .equationOnly: .equation
    }
  }
}
