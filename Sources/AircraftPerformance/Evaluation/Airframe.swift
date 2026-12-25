/// What a calculation states of the airplane it is for. A field left nil is unknown, not absent.
///
/// A package's documents, variation values and limits name the airframes they are for. Each is
/// judged against the fields stated here, and an unstated field contradicts nothing.
public struct Airframe: Sendable, Hashable, Codable {
  /// An airframe nothing is stated of.
  public static let unstated = Self()

  /// Its model designation, as the manuals print it.
  public var model: String?

  /// Its serial number, as the manuals print it.
  public var serial: String?

  /// Its model year.
  public var modelYear: Int?

  /// The ids of every modification it embodies, certifications included. An empty set says it has
  /// none, and nil that they aren't stated.
  public var embodied: Set<ModificationID>?

  /// An airframe with what is known of it.
  public init(
    model: String? = nil,
    serial: String? = nil,
    modelYear: Int? = nil,
    embodied: Set<ModificationID>? = nil
  ) {
    self.model = model
    self.serial = serial
    self.modelYear = modelYear
    self.embodied = embodied
  }
}
