/// A physical condition of a runway.
enum RunwayState: Sendable {
  case paved, firmGrass, shortGrass, longGrass, soft, earth, wetPaved, wetGrass, wetSoftGrass
  case standingWater, slush, wetSnow, drySnow, compactSnow, compactSnowUnpaved, ice, slippery
  case waterOperations

  static let grass: Set<Self> = [.firmGrass, .shortGrass, .longGrass]

  static let pavedContaminants: Set<Self> = [
    .standingWater, .slush, .wetSnow, .drySnow, .compactSnow, .ice
  ]

  static let contaminants = pavedContaminants.union([.compactSnowUnpaved])

  /// What a runway condition code below a wet runway's can mean.
  static let belowWet = contaminants.union([.slippery])
}

/// What the values of the runway axes cover. A value named here means the same in every package.
enum RunwayVocabulary {
  static let axes: Set<Axis> = [.runwaySurface, .runwayContamination, .runwayTexture]

  /// The inputs that describe a runway's condition.
  static let inputs: Set<Variable> = [.depth, .rwycc]

  static let grooved: AxisValue = "grooved"
  static let smooth: AxisValue = "smooth"
  static let textures: Set<AxisValue> = [grooved, smooth]

  /// The states a runway is reported in without the depth of what covers it.
  private static let toldWithoutDepth: Set<RunwayState> = [.wetPaved, .wetGrass, .drySnow]

  private static let surfaces: [String: Set<RunwayState>] = [
    "paved": [.paved],
    "dry": [.paved],
    "wet": [.wetPaved],
    "grass": RunwayState.grass,
    "dry-grass": RunwayState.grass,
    "soft-or-grass": RunwayState.grass.union([.soft]),
    "hard-grass": [.firmGrass],
    "short-grass": [.shortGrass],
    "grass-up-to-5-cm": [.shortGrass],
    "high-grass": [.longGrass],
    "grass-5-to-10-cm": [.longGrass],
    "grass-10-to-25-cm": [.longGrass],
    "grass-over-25-cm": [.longGrass],
    "wet-grass": [.wetGrass],
    "unpaved": RunwayState.grass.union([.earth]),
    "soft": [.soft],
    "water": [.standingWater],
    "smooth-water": [.waterOperations],
    "glassy-water": [.waterOperations],
    "slush": [.slush],
    "slush-wet-snow": [.slush, .wetSnow],
    "dry-snow": [.drySnow],
    "compact-snow": [.compactSnow, .compactSnowUnpaved],
    "melting-or-non-compacted-snow": [.slush, .wetSnow, .drySnow],
    "melting-or-not-tamped-snow": [.slush, .wetSnow, .drySnow],
    "wet-ice": [.ice],
    "icy": [.ice],
    "slippery": [.slippery],
    "contaminated": RunwayState.contaminants
  ]

  private static let contaminations: [String: Set<RunwayState>] = [
    "wet": [.wetPaved],
    "wet-grass": [.wetGrass],
    "wet-soft-grass": [.wetSoftGrass],
    "water": [.standingWater],
    "standing-water": [.standingWater],
    "slush": [.slush],
    "slush-wet-snow": [.slush, .wetSnow],
    "loose-snow": [.wetSnow, .drySnow],
    "dry-snow": [.drySnow],
    "compact-snow": [.compactSnow, .compactSnowUnpaved],
    "compacted-snow": [.compactSnow, .compactSnowUnpaved],
    "packed-snow": [.compactSnowUnpaved],
    "wet-ice": [.ice],
    "soft": [.soft]
  ]

  /// Whether a selection's runway is one reported without a depth: wet, or under dry snow. Its
  /// contamination says so or, where that is the baseline, its surface.
  static func isToldWithoutDepth(_ selection: ResolvedSelection, on axes: [String: Variation])
    -> Bool
  {
    let covered = [Axis.runwayContamination, .runwaySurface].lazy.map { axis in
      (selection[axis.rawValue] ?? []).reduce(into: Set<RunwayState>()) {
        $0.formUnion(states(of: $1, on: axis, among: axes))
      }
    }
    return covered.first { !$0.isEmpty }?.isDisjoint(with: toldWithoutDepth) == false
  }

  /// What a value of the surface or contamination axis covers, nothing for one not classified.
  static func states(of value: String, on axis: Axis, among axes: [String: Variation])
    -> Set<RunwayState>
  {
    guard let variation = axes[axis.rawValue],
      let declared = variation.values.first(where: { $0.name == value })
    else { return [] }
    guard axis == .runwayContamination else { return states(ofSurface: value) ?? [] }
    return states(
      ofContamination: declared,
      in: variation,
      hasSurfaceAxis: axes[Axis.runwaySurface.rawValue] != nil
    ) ?? []
  }

  /// What a `runway-surface` value covers, or nil for a value not classified.
  static func states(ofSurface value: String) -> Set<RunwayState>? {
    surfaces[value]
  }

  /// Whether a `runway-surface` value is grass when dry.
  static func isGrass(_ value: String) -> Bool {
    states(ofSurface: value)?.isDisjoint(with: RunwayState.grass) == false
  }

  /// Whether a value of the surface or contamination axis covers anything that a runway condition code
  /// below a wet runway's can mean.
  static func isBelowWet(_ value: String, on axis: Axis, among axes: [String: Variation]) -> Bool {
    !states(of: value, on: axis, among: axes).isDisjoint(with: RunwayState.belowWet)
  }

  /// Whether such a value may lie on grass: it implies no other surface.
  static func coversGrassBelowWet(
    _ value: String,
    on axis: Axis,
    among axes: [String: Variation]
  ) -> Bool {
    let surface = axes[axis.rawValue]?.values.first { $0.name == value }?
      .implies[Axis.runwaySurface.rawValue]
    return isBelowWet(value, on: axis, among: axes) && surface.map(isGrass) ?? true
  }

  /// What a `runway-contamination` value covers, nothing for the axis's baseline, or nil for a value
  /// not classified.
  ///
  /// Where the axis has no `slush` of its own, its `water` covers slush too. A `wet` that implies no
  /// surface, in a configuration with a surface axis, holds on wet grass too.
  static func states(
    ofContamination value: Variation.Value,
    in axis: Variation,
    hasSurfaceAxis: Bool
  ) -> Set<RunwayState>? {
    if value.name == axis.baseline { return [] }
    guard var states = contaminations[value.name] else { return nil }
    if value.name == "water" && !axis.valueNames.contains("slush") { states.insert(.slush) }
    let impliesSurface = value.implies[Axis.runwaySurface.rawValue] != nil
    if value.name == "wet" && hasSurfaceAxis && !impliesSurface { states.insert(.wetGrass) }
    return states
  }
}
