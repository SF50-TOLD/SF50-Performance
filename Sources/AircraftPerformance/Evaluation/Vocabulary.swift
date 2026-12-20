/// The controlled vocabulary every package shares, from Data-Extraction's `vocabulary.py`.
enum Vocabulary {
  /// The direction in which each variable worsens performance: `1` when a higher value is more
  /// conservative, `-1` when a lower one is. Variables whose worse side depends on the table have none.
  static let conservative: [String: Double] = [
    "weight": 1, "altitude": 1, "temperature": 1, "isa-deviation": 1, "headwind": -1, "tailwind": 1,
    "distance": 1, "rwycc": -1, "obstacle-height": 1, "approach-speed-increase": 1
  ]

  /// Inputs that are the two senses of one quantity, of which a calculation gives at most one non-zero.
  static let opposed: [(String, String)] = [("headwind", "tailwind")]

  /// Variables derived from two others when the calculation needs one the user didn't give.
  static let derived: [String: (String, String)] = [
    "isa-deviation": ("temperature", "altitude"),
    "temperature": ("isa-deviation", "altitude")
  ]

  /// The units of distances, which no correction may take to zero or below.
  static let lengths: Set<String> = ["ft", "m", "NM", "mi"]

  /// Whether moving `variable` toward `side` worsens performance, or `nil` when its worse side
  /// depends on the table.
  static func worsens(_ variable: String, toward side: Refusal.Side) -> Bool? {
    guard side != .within, let direction = conservative[variable] else { return nil }
    return (side == .above) == (direction > 0)
  }
}
