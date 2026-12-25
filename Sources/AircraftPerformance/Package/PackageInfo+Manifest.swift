extension DocumentInfo {
  init(id: String, entry: Manifest.Document) throws(Refusal) {
    self.init(
      id: id,
      title: entry.title,
      kind: try Kind(declared: entry.kind, as: "kind", by: id),
      partNumber: entry.partNumber,
      revision: entry.revision,
      status: try DocumentStatus(declared: entry.status, as: "status", by: id),
      appliesTo: entry.appliesTo,
      excludes: entry.excludes,
      isAlways: entry.always ?? false,
      effectivity: try entry.effectivity.map { clause throws(Refusal) in
        try EffectivityClause(clause, by: id)
      },
      errata: try entry.errata.map { erratum throws(Refusal) in try Erratum(erratum) }
    )
  }
}

extension EffectivityClause {
  /// The clause as `owner` declares it.
  init(_ clause: Effectivity, by owner: String) throws(Refusal) {
    self.init(
      text: clause.text,
      sources: clause.sources,
      models: clause.models,
      serials: clause.serials.map {
        SerialRange(prefix: $0.prefix, first: $0.first, last: $0.last)
      },
      modelYears: clause.modelYears.map { YearRange(first: $0.first, last: $0.last) },
      requires: Set(clause.requires.map(ModificationID.init(rawValue:))),
      excludes: Set(clause.excludes.map(ModificationID.init(rawValue:))),
      serialSuffix: try SerialSuffix(
        declared: clause.serialSuffix,
        as: "serial suffix",
        by: owner
      )
    )
  }
}

extension Erratum {
  init(_ entry: Manifest.Erratum) throws(Refusal) {
    self.init(
      table: entry.table,
      modifier: entry.modifier,
      status: try entry.status.map { status throws(Refusal) in try DataStatus.decoding(status) },
      reason: entry.reason,
      sources: entry.sources
    )
  }
}

extension ModificationInfo {
  init(id: String, entry: Manifest.Modification) {
    self.init(
      id: ModificationID(rawValue: id),
      kind: entry.kind,
      title: entry.title,
      sources: entry.sources
    )
  }
}

extension ConfigurationInfo {
  init(id: String, entry: Manifest.Configuration) {
    self.init(
      id: ConfigurationID(rawValue: id),
      base: entry.base,
      supplements: entry.supplements
    )
  }
}

extension VariationInfo {
  init(_ variation: Variation) throws(Refusal) {
    self.init(
      axis: Axis(rawValue: variation.name),
      kind: variation.kind,
      baseline: variation.baseline.map(AxisValue.init(rawValue:)),
      description: variation.description,
      allowsMultiple: variation.allowsMultiple,
      values: try variation.values.map { value throws(Refusal) in
        try VariationValueInfo(value, of: variation.name)
      }
    )
  }
}

extension VariationValueInfo {
  init(_ value: Variation.Value, of axis: String) throws(Refusal) {
    self.init(
      value: AxisValue(rawValue: value.name),
      label: value.label,
      implies: Dictionary(
        uniqueKeysWithValues: value.implies.map {
          (Axis(rawValue: $0.key), AxisValue(rawValue: $0.value))
        }
      ),
      effectivity: try value.effectivity.map { clause throws(Refusal) in
        try EffectivityClause(clause, by: axis)
      }
    )
  }
}

extension CompositeInfo {
  init(_ entry: Manifest.Composite) {
    let kind: Kind =
      switch entry.kind {
        case .range: .range
        case .schedule: .schedule
      }
    self.init(name: Identity(rawValue: entry.name), kind: kind, label: entry.label)
  }
}
