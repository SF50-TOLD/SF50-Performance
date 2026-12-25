/// Whether a readout is of a takeoff or a landing.
public enum Operation: String, CaseIterable, Codable, Sendable {
  /// A takeoff.
  case takeoff
  /// A landing.
  case landing
}
