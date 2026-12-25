/// What a package says of itself, as its public types give it.
struct PackageMetadata: Sendable {
  let documents: [DocumentInfo]
  let modifications: [ModificationInfo]
  let configurations: [ConfigurationInfo]
  let composites: [CompositeInfo]

  /// Each configuration's axes, sorted by axis.
  let variations: [ConfigurationID: [VariationInfo]]

  /// Every model designation an effectivity clause names, sorted.
  let models: [String]

  /// - Parameters:
  ///   - manifest: The package's manifest.
  ///   - axes: A configuration's axes, with its overrides applied.
  init(manifest: Manifest, axes: (String) -> [String: Variation]) throws(Refusal) {
    documents = try manifest.documents.sorted { $0.key < $1.key }
      .map { id, entry throws(Refusal) in try DocumentInfo(id: id, entry: entry) }
    modifications = (manifest.modifications ?? [:]).sorted { $0.key < $1.key }
      .map { ModificationInfo(id: $0.key, entry: $0.value) }
    configurations = manifest.configurations.sorted { $0.key < $1.key }
      .map { ConfigurationInfo(id: $0.key, entry: $0.value) }
    composites = (manifest.composites ?? []).map(CompositeInfo.init)
    var variations = [ConfigurationID: [VariationInfo]]()
    for name in manifest.configurations.keys {
      variations[ConfigurationID(rawValue: name)] = try axes(name).values
        .sorted { $0.name < $1.name }
        .map { variation throws(Refusal) in try VariationInfo(variation) }
    }
    self.variations = variations
    let clauses =
      documents.flatMap(\.effectivity) + (try Self.valueAndLimitClauses(of: manifest))
    models = Set(clauses.flatMap(\.models)).sorted()
  }

  /// The clauses of every declared axis value and limit, whether or not a configuration has it.
  private static func valueAndLimitClauses(of manifest: Manifest) throws(Refusal)
    -> [EffectivityClause]
  {
    let ofValues = manifest.variations.flatMap { axis, variation in
      variation.values.values.flatMap(\.effectivity).map { (owner: axis, clause: $0) }
    }
    let ofLimits = manifest.limits.flatMap { limit in
      (limit.effectivity ?? []).map { (owner: limit.name, clause: $0) }
    }
    return try (ofValues + ofLimits).map { owner, clause throws(Refusal) in
      try EffectivityClause(clause, by: owner)
    }
  }
}
