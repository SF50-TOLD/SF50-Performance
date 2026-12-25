/// What a runway is made of, and whether pavement is grooved or porous, as some manuals' figures for
/// a wet or contaminated runway depend on it.
public enum SurfaceType: String, Codable, CaseIterable, Sendable {
  /// A paved surface without grooving or a porous friction course.
  case paved
  /// A grooved paved surface.
  case grooved
  /// A paved surface with a porous friction course.
  case pfc
  /// A grass or turf surface.
  case turf

  /// Whether this surface type is unpaved (grass/turf)
  public var isTurf: Bool { self == .turf }

  /// Whether this surface type has grooved or PFC treatment
  public var isGroovedOrPFC: Bool { self == .grooved || self == .pfc }
}
