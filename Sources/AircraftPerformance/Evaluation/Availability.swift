/// What a package says of a configuration, a selection and an airframe without any inputs.
extension PerformancePackage {
  /// The modifiers of an identity's result, or of the result it is produced from.
  func outputModifiers(of identity: String) -> [Modifier] {
    modifiersByResult[identity] ?? []
  }

  /// The modifiers of one of the inputs of an identity's table.
  func inputModifiers(of identity: String, variable: String) -> [Modifier] {
    modifiersByResult["\(Modifier.inputTarget)\(identity):\(variable)"] ?? []
  }

  /// The combinations that produce an identity.
  func combinations(producing identity: String) -> [Combination] {
    combinations.filter { $0.produces == identity }
  }

  /// The solutions that produce an identity.
  func solutions(producing identity: String) -> [Solution] {
    solutions.filter { $0.produces == identity }
  }

  /// A configuration's variation axes: the package's, with the configuration's overrides applied.
  func declaredVariations(in configuration: String) -> [String: Variation] {
    configurationVariations[configuration] ?? variationsByName
  }

  /// The selection a configuration's axes give the chosen values on an airframe.
  func resolve(
    _ choices: [String: VariationChoice],
    configuration: String,
    airframe: Airframe = Airframe()
  ) throws(Refusal) -> Selection {
    try Selection.resolve(
      declaredVariations(in: configuration),
      choices: choices,
      airframe: airframe,
      ineffective: ineffectiveValues(in: configuration)
    )
  }

  /// Each axis and value no airframe of a configuration has, as its `ineffective` refusals give
  /// them.
  func ineffectiveValues(in configuration: String) -> Set<AxisPair> {
    Set(
      (refusals[configuration] ?? []).filter { $0.kind == .ineffective }.flatMap { refusal in
        refusal.conditions.compactMap { axis, value in
          value.map { AxisPair(axis: axis, value: $0) }
        }
      }
    )
  }

  /// Why the airframe can't have a configuration: a document of it is for other airframes, or the
  /// airframe needs a supplement the configuration lacks. Nil when nothing stated rules it out.
  func refusal(of configuration: String, on airframe: Airframe) -> Refusal? {
    let included = configurationDocuments[configuration] ?? []
    for name in included.sorted() {
      let effectivity = documentEntries[name]?.effectivity ?? []
      if !effectivity.admit(airframe) {
        return Refusal(
          .ineffectiveSelection,
          "\(configuration): \(name) is for \(effectivity.wording), which the airframe isn't"
        )
      }
    }
    for name in supplements(addableTo: included) {
      for clause in documentEntries[name]?.effectivity ?? []
      where !clause.requires.isEmpty && clause.definitelyHolds(airframe) {
        return Refusal(
          .ineffectiveSelection,
          "\(configuration): the airframe needs the configuration with \(name), which is for \([clause].wording)"
        )
      }
    }
    return nil
  }

  /// Refuses a configuration or a selected value the airframe can't have.
  func refuseAirframe(
    _ airframe: Airframe,
    configuration: String,
    selection: ResolvedSelection
  ) throws(Refusal) {
    if let refusal = refusal(of: configuration, on: airframe) { throw refusal }
    let axes = declaredVariations(in: configuration)
    for (axis, names) in selection.sorted(by: { $0.key < $1.key }) {
      for name in names.sorted() {
        guard let effectivity = try axes[axis]?.value(name).effectivity else { continue }
        if !effectivity.admit(airframe) {
          throw Refusal(
            .ineffectiveSelection,
            "\(axis)=\(name) is for \(effectivity.wording), which the airframe isn't"
          )
        }
      }
    }
  }

  /// The refusals of a configuration that refuse an identity under a selection wherever their tests
  /// hold, `ineffective` ones judged against what the user's choices resolve to. With no reader
  /// named, they are those of either.
  func refusals(
    of identity: String,
    in configuration: String,
    selection: ResolvedSelection,
    requested: ResolvedSelection,
    reader: TableReader?
  ) -> [PackageRefusal] {
    (refusals[configuration] ?? []).filter { refusal in
      refusal.isFor(reader)
        && refusal.concerns(
          identity,
          selection: refusal.kind == .ineffective ? requested : selection
        )
    }
  }

  /// Whether a limit applies under a selection on an airframe, or might, its tests aside: the
  /// selection has every value its conditions name, or leaves unset an equipment axis whose value
  /// named the airframe might have, and nothing stated of the airframe rules it out.
  func mightApply(
    _ limit: PackageLimit,
    in configuration: String,
    selection: ResolvedSelection,
    airframe: Airframe
  ) -> Bool {
    limit.admits(airframe)
      && limit.conditions.allSatisfy { axis, value in
        if let selected = selection[axis] { return selected.contains(value) }
        return mightHave(AxisPair(axis: axis, value: value), in: configuration, airframe: airframe)
      }
  }

  /// Whether an airframe that doesn't state its value of an equipment axis might have this one.
  func mightHave(
    _ unset: AxisPair,
    in configuration: String,
    airframe: Airframe
  ) -> Bool {
    guard let variation = declaredVariations(in: configuration)[unset.axis], variation.isEquipment,
      !ineffectiveValues(in: configuration).contains(unset)
    else { return false }
    return variation.values.contains { $0.name == unset.value && $0.effectivity.admit(airframe) }
  }

  /// The supplements a configuration including these documents lacks but could add: those that
  /// aren't always in it, apply to its base, and neither exclude nor are excluded by one of its
  /// documents.
  private func supplements(addableTo included: Set<String>) -> [String] {
    let present = documents.filter { included.contains($0.id) }
    let bases = Set(present.filter { $0.kind == .base }.map(\.id))
    let excluded = Set(present.flatMap(\.excludes))
    return documents.filter { document in
      document.kind == .supplement && !included.contains(document.id) && !document.isAlways
        && (document.appliesTo.isEmpty || !bases.isDisjoint(with: document.appliesTo))
        && !excluded.contains(document.id) && included.isDisjoint(with: document.excludes)
    }
    .map(\.id)
  }
}
