/// What every package's units mean, which no package declares.
enum Vocabulary {
  /// The units of distances, which no correction may take to zero or below.
  static let lengths: Set<String> = ["ft", "m", "NM", "mi"]

  /// The unit of a pure number.
  static let dimensionless = "1"

  /// The unit of the airspeed a true airspeed is converted from.
  static let calibrated = "kcas"

  /// The unit of a true airspeed.
  static let trueAirspeed = "ktas"
}

extension RawRepresentable where RawValue == String {
  /// A word a package declares, which is refused by name when it is none of the words this reader
  /// knows.
  init(declared word: String, as meaning: String, by owner: String) throws(Refusal) {
    guard let known = Self(rawValue: word) else {
      throw Refusal(
        .invalidPackage,
        "\(owner) declares the \(meaning) \(word.debugDescription), which this reader doesn't know"
      )
    }
    self = known
  }
}
