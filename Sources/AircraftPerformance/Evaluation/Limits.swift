/// An operating limit a configuration records.
struct PackageLimit: Sendable {
  let name: String

  /// The limiting number, the identity whose result it is, or the values it allows of an axis.
  let value: Manifest.LimitValue

  let unit: String
  let conditions: VariationValues
  let bounds: String?

  /// The side of its value that what it bounds must stay on; nil for a limit only recorded.
  let side: LimitExceedance.Side?

  /// Whether it bounds the values chosen on a variation axis.
  var boundsAxis: Bool { side == .among }

  let identities: [String]
  let `where`: [Test]
  let requires: Set<String>
  let excludes: Set<String>
  let sources: [String]
  let ifGiven: Bool

  /// Whether it excludes the value itself.
  let isStrict: Bool

  /// The airframes it applies to, as clauses of which any one may hold; empty for every one.
  let effectivity: [Effectivity]

  /// ``effectivity`` as the public types give it.
  let clauses: [EffectivityClause]

  /// Why a limit only recorded bounds nothing.
  let unenforced: String?

  /// Its `requires` and `excludes` as a clause.
  private var ownModifications: Effectivity {
    Effectivity(requiring: requires.sorted(), excluding: excludes.sorted())
  }

  init(_ entry: Manifest.Limit) throws(Refusal) {
    name = entry.name
    value = entry.value
    unit = entry.unit ?? ""
    conditions = entry.conditions ?? [:]
    bounds = entry.bounds
    side = try entry.side.map { side throws(Refusal) in
      try LimitExceedance.Side(declared: side, as: "side", by: entry.name)
    }
    identities = entry.identities ?? []
    self.where = try Test.list(entry.where)
    requires = Set(entry.requires ?? [])
    excludes = Set(entry.excludes ?? [])
    sources = entry.sources
    ifGiven = entry.ifGiven ?? false
    isStrict = entry.strict ?? false
    effectivity = entry.effectivity ?? []
    clauses = try effectivity.map { clause throws(Refusal) in
      try EffectivityClause(clause, by: entry.name)
    }
    unenforced = entry.unenforced
    if let bounds, side == nil {
      throw Refusal(.invalidPackage, "\(name) bounds \(bounds) without declaring a side")
    }
    if case .values = value, boundsAxis { return }
    if case .values = value {
      throw Refusal(.invalidPackage, "\(name) lists values, but doesn't bound a variation axis")
    }
    guard !boundsAxis else {
      throw Refusal(.invalidPackage, "\(name) bounds a variation axis, but lists no values")
    }
  }

  /// Whether it is a maximum, given as a number it allows, on a solution's variable for the
  /// identity solved for.
  func caps(_ solution: Solution) -> Bool {
    guard case .number = value else { return false }
    return bounds == solution.variable && side == .maximum && !isStrict
      && identities.contains(solution.identity)
  }

  /// Whether it bounds an identity's own result, so that it is checked once that is computed.
  func boundsResult(of identity: String) -> Bool {
    bounds == identity && identities.contains(identity)
  }

  /// Whether the bounded variable's value is on the permitted side of the limit, or on it unless
  /// the limit is strict.
  func isWithin(_ value: Double, limit: Double) -> Bool {
    if value == limit { return !isStrict }
    return side == .maximum ? value < limit : value > limit
  }

  /// Whether nothing stated of the airframe says the limit doesn't apply to it.
  func admits(_ airframe: Airframe) -> Bool {
    ownModifications.admits(airframe) && effectivity.admit(airframe)
  }

  /// The conditions on axes a selection leaves unset.
  func unsetConditions(_ selection: ResolvedSelection) -> VariationValues {
    conditions.filter { selection[$0.key] == nil }
  }

  /// What the selection or the airframe doesn't state that could lift the limit, for a message;
  /// empty when nothing could.
  func liftedBy(_ selection: ResolvedSelection, _ airframe: Airframe) -> String {
    var reasons = unsetConditions(selection).sorted { $0.key < $1.key }.map { axis, value in
      "it applies with \(axis)=\(value); choose \(axis) if it differs"
    }
    if !ownModifications.modifications.isEmpty, airframe.embodied == nil {
      let required = requires.isEmpty ? "no modification required" : listed(requires)
      let excluded = excludes.isEmpty ? "" : " and without \(listed(excludes))"
      reasons.append(
        "it applies with \(required)\(excluded); state the embodied modifications if they differ"
      )
    }
    if let unstated = unstatedEffectivity(airframe) { reasons.append(unstated) }
    return reasons.isEmpty ? "" : " (\(reasons.joined(separator: "; ")))"
  }

  private func listed(_ modifications: Set<String>) -> String {
    modifications.sorted().joined(separator: ", ")
  }

  private func unstatedEffectivity(_ airframe: Airframe) -> String? {
    let admitting = effectivity.filter { $0.admits(airframe) }
    guard !admitting.isEmpty, !admitting.contains(where: { $0.definitelyHolds(airframe) }) else {
      return nil
    }
    var seen = Set<String>()
    let unstated = admitting.flatMap { $0.judged(airframe) }
      .filter { $0.isMet == nil && seen.insert($0.field).inserted }
      .map(\.field)
    return
      "it applies to \(admitting.wording); state the airframe's \(unstated.joined(separator: " and ")) if it isn't one"
  }
}
