extension Dataflow {
  /// An identity a walk reaches, and how it is read there.
  struct Node: Hashable {
    let identity: String
    let choices: [String: VariationChoice]
    var supplied: Set<String> = []
    var isCorrected = true
    var isOptional = false

    /// The variables bands set to the values they lie between.
    var banded: Set<String> = []
  }

  /// What a walk finds at one identity.
  struct Step {
    let node: Node
    let selection: ResolvedSelection
    let producers: [Declaration]
    let corrections: [Declaration]
    let interpolations: [Declaration]
    let others: [Declaration]

    /// What the inputs given say of the tests of what the identity is read from.
    let inputs: GivenInputs?
  }

  struct DataKey: Hashable {
    let identity: String
    let choices: [String: VariationChoice]
    var isCorrected = true
  }
}

extension Dataflow {
  /// Visits every identity `root` can be computed from.
  ///
  /// A modifier is optional, so what it reads is followed only where its conditions match. A test of
  /// a selected value on an unset axis only has to be possible in a walk that isn't ``Match/matching``,
  /// so that an axis a correction's own value depends on is met.
  ///
  /// - Parameters:
  ///   - match: Which tables, combinations, solutions and interpolations are followed.
  ///   - opened: The axes that count as unset where they are left at their baselines.
  ///   - inputs: The inputs given, where only what may apply at them is followed.
  ///   - others: Further declarations to follow at an identity.
  private func walk(
    _ root: String,
    _ choices: [String: VariationChoice],
    match: Match,
    opening opened: Set<String> = [],
    at inputs: GivenInputs? = nil,
    others: (Node, ResolvedSelection) -> [Declaration] = { _, _ in [] },
    visit: (Step) -> Void
  ) {
    var pending = [Node(identity: root, choices: choices)]
    var seen = Set<Node>()
    while let node = pending.popLast() {
      guard seen.insert(node).inserted,
        let selection = selection(of: node.choices, opening: opened)
      else { continue }
      let step = step(at: node, selection, match, inputs, others: others(node, selection))
      visit(step)
      let followed =
        step.producers + step.interpolations + step.others
        + step.corrections.filter { isChosen($0, selection) }
      pending += followed.flatMap { nodes(readBy: $0, from: step.node) }
    }
  }

  /// What a walk finds at a node. A band reads the identity at the values it lies between, so the
  /// inputs say nothing of that variable below it.
  private func step(
    at node: Node,
    _ selection: ResolvedSelection,
    _ match: Match,
    _ inputs: GivenInputs?,
    others: [Declaration]
  ) -> Step {
    let given = inputs?.varying(node.supplied.union(node.banded))
    let bands = (interpolations[node.identity] ?? []).filter {
      admits($0, selection, match, at: given)
    }
    var banded = node
    banded.banded.formUnion(bands.flatMap(\.reads).map(\.name))
    let below = inputs?.varying(banded.supplied.union(banded.banded))
    func applying(_ declarations: [Declaration]?) -> [Declaration] {
      (declarations ?? []).filter { admits($0, selection, match, at: below) }
    }
    return Step(
      node: banded,
      selection: selection,
      producers: applying(producers[node.identity]),
      corrections: node.isCorrected ? applying(corrections[node.identity]) : [],
      interpolations: bands,
      others: others,
      inputs: below
    )
  }

  private func nodes(readBy declaration: Declaration, from node: Node) -> [Node] {
    let choices = node.choices.merging(declaration.under.mapValues(VariationChoice.one)) { $1 }
    return declaration.reads
      .filter { package.identityNames.contains($0.name) && !node.supplied.contains($0.name) }
      .map { read in
        Node(
          identity: read.name,
          choices: choices,
          supplied: node.supplied.union(read.supplies),
          isCorrected: node.isCorrected && read.isCorrected,
          isOptional: node.isOptional || read.isOptional,
          banded: node.banded
        )
      }
  }

  /// The unset axes an identity can't be given without, at the inputs where they are given, each with
  /// the reasons of the `unselected` refusals that name it.
  func neededAxes(
    of identity: String,
    _ choices: [String: VariationChoice],
    at inputs: GivenInputs? = nil
  ) -> [String: [String]] {
    var needed = [String: [String]]()
    walk(identity, choices, match: .consistent, at: inputs) { step in
      for refusal in unselected(step.node.identity, step.selection) {
        for axis in refusal.unsetAxes { needed[axis, default: []].append(refusal.reason) }
      }
      for declaration in step.producers + step.interpolations {
        for axis in namedAxes(of: declaration, step.selection, at: step.inputs)
        where step.selection[axis] == nil {
          needed[axis, default: []] += []
        }
      }
    }
    return needed.filter { axes[$0.key] != nil }
  }

  /// Whether a table, combination, solution or interpolation an identity is computed from names an
  /// axis whose choice is left open, or a correction that would refuse it for want of its own data.
  func isConditioned(
    _ identity: String,
    on axis: String,
    _ choices: [String: VariationChoice]
  ) -> Bool {
    var isNamed = false
    walk(identity, choices, match: .consistent, opening: [axis]) { step in
      let lacking = step.corrections.filter(isLackingData)
      isNamed =
        isNamed
        || (step.producers + step.interpolations + lacking).contains {
          namedAxes(of: $0, [:]).contains(axis)
        }
    }
    return isNamed
  }

  /// Whether anything an identity is computed from under chosen values, a correction included, names
  /// an axis.
  func isComputed(
    _ identity: String,
    from axis: String,
    _ choices: [String: VariationChoice]
  ) -> Bool {
    var isNamed = false
    walk(identity, choices, match: .consistent) { step in
      isNamed =
        isNamed
        || (step.producers + step.interpolations + step.corrections).contains {
          namedAxes(of: $0, [:]).contains(axis)
        }
    }
    return isNamed
  }

  /// Every axis of the configuration that anything about an identity names, the limits on it and what
  /// their values are computed from included.
  func axes(metBy identity: String, _ choices: [String: VariationChoice]) -> Set<String> {
    var found = Set<String>()
    let opened = Set(axes.keys)
    walk(identity, choices, match: .consistent, opening: opened, others: possibleLimits(on:_:)) {
      step in
      for declaration in step.producers + step.interpolations + step.corrections {
        found.formUnion(namedAxes(of: declaration, [:]))
      }
      found.formUnion(refusedAxes(step.node.identity, step.selection))
      found.formUnion(limitedAxes(step.node.identity, step.selection))
    }
    return found.filter { axes[$0] != nil }
  }

  private func unselected(_ identity: String, _ selection: ResolvedSelection) -> [PackageRefusal] {
    refusals(of: identity, selection).filter { $0.kind == .unselected && $0.where.isEmpty }
  }

  private func refusals(of identity: String, _ selection: ResolvedSelection) -> [PackageRefusal] {
    package.refusals(
      of: identity,
      in: configuration,
      selection: selection,
      requested: selection,
      reader: reader
    )
  }

  /// The axes of the refusals that may concern an identity. A value no airframe has is refused for
  /// every identity, which doesn't make its axis bear on this one.
  private func refusedAxes(_ identity: String, _ selection: ResolvedSelection) -> Set<String> {
    let refusals = (package.refusals[configuration] ?? []).filter { refusal in
      refusal.kind != .ineffective && refusal.isFor(reader) && refusal.covers(identity)
        && refusal.conditions.allSatisfy { axis, value in
          value.map { meets($0, on: axis, selection, .consistent) } ?? true
        }
    }
    return Set(refusals.flatMap(\.conditions.keys))
  }

  /// The limits on an identity whose conditions a selection meets, or may, an axis it leaves unset
  /// taking any value.
  private func limits(on identity: String, _ selection: ResolvedSelection) -> [PackageLimit] {
    (package.limits[configuration] ?? []).filter { limit in
      limit.bounds != nil && limit.identities.contains(identity) && limit.admits(airframe)
        && limit.conditions.allSatisfy { meets($1, on: $0, selection, .consistent) }
    }
  }

  private func possibleLimits(on node: Node, _ selection: ResolvedSelection) -> [Declaration] {
    limits(on: node.identity, selection).map {
      Declaration($0, under: limit($0, unsetUnder: selection))
    }
  }

  /// The axes that limits on an identity bound, and those that decide which of them apply.
  private func limitedAxes(_ identity: String, _ selection: ResolvedSelection) -> Set<String> {
    limits(on: identity, selection).reduce(into: []) { axes, limit in
      axes.formUnion(limit.conditions.keys)
      axes.formUnion(limit.where.flatMap(\.selectedAxes))
      if limit.boundsAxis, let axis = limit.bounds { axes.insert(axis) }
    }
  }
}

// MARK: - Tables

extension Dataflow {
  /// The tables an identity may be read from under chosen values, whatever the inputs.
  func tables(of identity: String, _ choices: [String: VariationChoice]) -> [PackageTable] {
    var found = [PackageTable]()
    walk(identity, choices, match: .consistent) { step in
      found += (tables[step.node.identity] ?? []).filter {
        admits(Declaration($0), step.selection, .consistent)
      }
    }
    return found
  }
}

// MARK: - Inputs

extension Dataflow {
  /// The user inputs an identity is computed from under chosen values.
  func inputs(of identity: String, _ choices: [String: VariationChoice]) -> [String: Usage] {
    var found = [String: Usage]()
    walk(identity, choices, match: .matching, others: checks) { step in
      let declarations =
        step.producers + step.interpolations + step.corrections + step.others
      for read in declarations.flatMap(\.reads) where isUserInput(read.name, step.node.supplied) {
        let isRequired = !step.node.isOptional && !read.isOptional
        found[read.name, default: Usage()].formUnion(
          Usage(isRequired: isRequired, values: [read.onlyValue])
        )
      }
    }
    return found
  }

  private func isUserInput(_ name: String, _ supplied: Set<String>) -> Bool {
    !package.identityNames.contains(name) && package.variables[name]?.role == .input
      && !isSupplied(name, by: supplied)
  }

  /// Whether a variable is set, or derived from variables that all are.
  private func isSupplied(
    _ name: String,
    by supplied: Set<String>,
    visiting: Set<String> = []
  ) -> Bool {
    if supplied.contains(name) { return true }
    guard let derivation = package.variables[name]?.derivation, !visiting.contains(name) else {
      return false
    }
    let visiting = visiting.union([name])
    return derivation.sources.allSatisfy { isSupplied($0, by: supplied, visiting: visiting) }
  }

  /// What the limits and the refusals that depend on inputs read in checking an identity.
  private func checks(of node: Node, _ selection: ResolvedSelection) -> [Declaration] {
    limitChecks(of: node.identity, selection)
      + refusals(of: node.identity, selection).filter { !$0.where.isEmpty }.map { refusal in
        Declaration(
          reads: refusal.where.flatMap(\.variables).map {
            Declaration.Read(name: $0, isOptional: true)
          }
        )
      }
  }

  private func limitChecks(of identity: String, _ selection: ResolvedSelection) -> [Declaration] {
    (package.limits[configuration] ?? []).filter { limit in
      limit.side != nil && limit.identities.contains(identity)
        && package.mightApply(
          limit,
          in: configuration,
          selection: selection,
          airframe: airframe
        )
    }
    .map { Declaration($0, under: limit($0, unsetUnder: selection)) }
  }

  private func limit(_ limit: PackageLimit, unsetUnder selection: ResolvedSelection)
    -> VariationValues
  {
    guard case .identity = limit.value else { return [:] }
    return limit.unsetConditions(selection)
  }
}

// MARK: - Data

extension Dataflow {
  /// The refusals that refuse an identity under a selection whatever the inputs.
  private func unconditional(_ identity: String, _ selection: ResolvedSelection)
    -> [PackageRefusal]
  {
    refusals(of: identity, selection).filter { $0.kind != .unselected && $0.where.isEmpty }
  }

  private func consistentProducers(of identity: String, _ selection: ResolvedSelection)
    -> [Declaration]
  {
    (producers[identity] ?? []).filter { admits($0, selection, .consistent) }
  }

  /// Whether the package has data for an identity under the chosen values: no refusal applies to it
  /// whatever the inputs, no correction that applies whatever the inputs lacks its own data, and
  /// something that may give it reads only identities that have data too.
  /// An `unselected` refusal says an axis is still to be chosen, so it isn't a want of data.
  /// Data either reader has is data for both together.
  func hasData(_ identity: String, _ choices: [String: VariationChoice]) -> Bool {
    if !byReader.isEmpty { return byReader.contains { $0.hasData(identity, choices) } }
    return hasData(DataKey(identity: identity, choices: choices), visiting: [])
  }

  private func hasData(_ key: DataKey, visiting: Set<DataKey>) -> Bool {
    if let known = data[key] { return known }
    guard !visiting.contains(key), let selection = selection(of: key.choices) else { return false }
    let inner = visiting.union([key])
    let found =
      unconditional(key.identity, selection).isEmpty
      && !(key.isCorrected && isMiscorrected(key.identity, selection))
      && consistentProducers(of: key.identity, selection).contains { producer in
        keys(readBy: producer, from: key).allSatisfy { hasData($0, visiting: inner) }
      }
    // What a cycle cut short holds only for the walk that cut it.
    if visiting.isEmpty { data[key] = found }
    return found
  }

  /// Whether a correction applies to an identity whatever the inputs, but takes its amount from what
  /// the configuration doesn't give.
  private func isMiscorrected(_ identity: String, _ selection: ResolvedSelection) -> Bool {
    (corrections[identity] ?? []).contains {
      isLackingData($0) && isCertain($0, selection)
    }
  }

  private func keys(readBy producer: Declaration, from key: DataKey) -> [DataKey] {
    let node = Node(
      identity: key.identity,
      choices: key.choices,
      isCorrected: key.isCorrected
    )
    return nodes(readBy: producer, from: node).map {
      DataKey(identity: $0.identity, choices: $0.choices, isCorrected: $0.isCorrected)
    }
  }

  /// The refusals that leave an identity without data under the chosen values: its own, else those
  /// of the identities it can't be computed without. Where neither reader has data, they are those
  /// of the tables' reader, which a figure is refused by last.
  func obstacles(to identity: String, _ choices: [String: VariationChoice]) -> [PackageRefusal] {
    if let tables = byReader.first {
      return hasData(identity, choices) ? [] : tables.obstacles(to: identity, choices)
    }
    return obstacles(to: DataKey(identity: identity, choices: choices), visiting: [])
  }

  private func obstacles(to key: DataKey, visiting: Set<DataKey>) -> [PackageRefusal] {
    guard !visiting.contains(key), !hasData(key, visiting: []),
      let selection = selection(of: key.choices)
    else { return [] }
    let own = unconditional(key.identity, selection)
    if !own.isEmpty { return own }
    let inner = visiting.union([key])
    return consistentProducers(of: key.identity, selection)
      .flatMap { keys(readBy: $0, from: key) }
      .flatMap { obstacles(to: $0, visiting: inner) }
  }
}

/// How an input is read.
struct Usage {
  var isRequired = false

  /// The one value each reading is published for, nil for a reading of any value.
  var values: Set<Double?> = []

  mutating func formUnion(_ other: Self) {
    isRequired = isRequired || other.isRequired
    values.formUnion(other.values)
  }
}
