import Synchronization

/// A configuration's declarations by the identity each gives, which no airframe or choice changes.
struct DataflowIndex: Sendable {
  /// The configuration's axes, by name.
  let axes: [String: Variation]

  /// Each axis and value no airframe of the configuration has.
  let ineffective: Set<AxisPair>

  let tables: [String: [PackageTable]]
  let producers: [String: [Dataflow.Declaration]]
  let corrections: [String: [Dataflow.Declaration]]
  let interpolations: [String: [Dataflow.Declaration]]

  /// Every identity the configuration can give.
  let identities: Set<String>

  init(package: PerformancePackage, configuration: String, reader: TableReader?) {
    axes = package.declaredVariations(in: configuration)
    ineffective = package.ineffectiveValues(in: configuration)
    let included = package.configurationDocuments[configuration] ?? []
    let sources = package.configurationTables[configuration] ?? [:]
    let tables = Dictionary(
      grouping: zip(package.tables, package.tableDeclarations).filter { table, _ in
        sources[table.path] == table.document
      },
      by: \.0.identity
    )
    self.tables = tables.mapValues { $0.map(\.0) }
    let combinations = package.combinations.filter {
      $0.isFor(reader) && Set($0.withDocuments).isSubset(of: included)
    }
    let corrections = zip(package.modifiers, package.modifierDeclarations).filter { modifier, _ in
      modifier.isFor(reader) && Set(modifier.withDocuments).isSubset(of: included)
    }
    let modifiers = corrections.map(\.0)
    producers = Self.producers(
      tables: tables.mapValues { $0.map(\.1) },
      combinations: combinations,
      solutions: package.solutions,
      modifiers: modifiers,
      names: package.identityNames
    )
    self.corrections = Self.grouped(corrections) { ($0.0.correctedIdentity, $0.1) }
    interpolations = Self.grouped(package.interpolations.filter { $0.applies(with: included) }) {
      ($0.identity, Dataflow.Declaration($0))
    }
    identities = Self.reachable(
      from: Set(tables.keys)
        .union(combinations.map(\.produces))
        .union(package.solutions.map(\.produces)),
      by: modifiers
    )
  }

  private static func grouped<Entry>(
    _ entries: [Entry],
    _ declaration: (Entry) -> (String, Dataflow.Declaration)
  ) -> [String: [Dataflow.Declaration]] {
    entries.map(declaration).reduce(into: [:]) { $0[$1.0, default: []].append($1.1) }
  }

  /// Each identity's tables, combinations and solutions, and for one without tables the targets of
  /// the modifiers that produce it.
  private static func producers(
    tables: [String: [Dataflow.Declaration]],
    combinations: [Combination],
    solutions: [Solution],
    modifiers: [Modifier],
    names: Set<String>
  ) -> [String: [Dataflow.Declaration]] {
    var producers = tables
    for combination in combinations {
      producers[combination.produces, default: []].append(
        Dataflow.Declaration(combination, identities: names)
      )
    }
    for solution in solutions {
      producers[solution.produces, default: []].append(Dataflow.Declaration(solution))
    }
    for modifier in modifiers {
      guard let produced = modifier.produces, tables[produced] == nil else { continue }
      producers[produced, default: []].append(
        Dataflow.Declaration(reads: [.init(name: modifier.targetIdentity)])
      )
    }
    return producers
  }

  /// The identities given directly, and those modifiers produce from them.
  private static func reachable(from direct: Set<String>, by modifiers: [Modifier]) -> Set<String> {
    let produced = modifiers.compactMap { modifier in
      direct.contains(modifier.targetIdentity) ? modifier.produces : nil
    }
    let grown = direct.union(produced)
    return grown == direct ? direct : reachable(from: grown, by: modifiers)
  }

  struct Key: Hashable {
    let configuration: String
    let reader: TableReader?
  }
}

extension PerformancePackage {
  /// A configuration's index of what one reader's calculations use, or with none named, either's,
  /// built when first asked for.
  func dataflowIndex(of configuration: String, for reader: TableReader? = nil) -> DataflowIndex {
    let key = DataflowIndex.Key(configuration: configuration, reader: reader)
    if let known = dataflowIndexes.withLock({ $0[key] }) { return known }
    let index = DataflowIndex(package: self, configuration: configuration, reader: reader)
    dataflowIndexes.withLock { $0[key] = index }
    return index
  }

  /// Every identity a configuration can give.
  func identities(in configuration: String) -> Set<String> {
    dataflowIndex(of: configuration).identities
  }
}
