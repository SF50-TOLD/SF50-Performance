public import Foundation
import Synchronization

/// A format 2 data package: one aircraft type's documents, configurations, variations and the
/// declarations that compute its figures.
///
/// A package is read from its directory, which holds `manifest.json`, each document's CSVs and each
/// configuration's `regressions/`. Tables are read when first looked up. Data-Extraction's
/// `docs/data-package.md` specifies the format.
public final class PerformancePackage: Sendable {
  /// The package formats this reader reads.
  public static let supportedFormats: Set<Int> = [2]

  /// The equation format this reader reads.
  public static let supportedEquationFormat = "1.0"

  /// The aircraft type's identifier, e.g. `sf50`.
  public let aircraft: String

  /// The aircraft type's name, e.g. `Cirrus SF50 Vision Jet`.
  public let title: String

  /// The package directory.
  public let root: URL

  let configurations: [String: [String: String]]
  let configurationDocuments: [String: Set<String>]
  let variations: [String: Variation]
  let tables: [PackageTable]
  let modifiers: [Modifier]
  let combinations: [Combination]
  let interpolations: [Interpolation]
  let solutions: [Solution]
  let units: [String: Set<String>]
  let limits: [String: [PackageLimit]]
  let standardTemperature: Atmosphere.Definition?
  let documents: [String: Manifest.Document]

  /// Every identity a table, modifier, combination or solution defines.
  public let identities: Set<String>

  /// The identities whose tables answer yes or no, so that between printed values each is the lesser.
  let yesOrNo: Set<String>

  private let tablesByIdentity: [String: [PackageTable]]
  let loadedEquations = Mutex<[String: PackageEquation]>([:])
  let loadedResiduals = Mutex<[String: Residual]?>(nil)

  /// The package's configuration names.
  public var configurationNames: [String] { configurations.keys.sorted() }

  /// Reads the package in `directory`.
  ///
  /// - Throws: ``PerformanceDataError/missingResource(path:)`` where the directory holds no manifest,
  ///   ``PerformanceDataError/unsupportedPackageFormat(package:format:)`` for a format this reader
  ///   doesn't read, ``PerformanceDataError/unreadableResource(path:underlying:)`` for a manifest it
  ///   can't read or decode, and a ``Refusal`` of kind ``Refusal/Kind/invalidPackage`` for declarations
  ///   it can't use.
  public convenience init(directory: URL) throws {
    let url = directory.appending(path: "manifest.json")
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch CocoaError.fileReadNoSuchFile {
      throw PerformanceDataError.missingResource(path: url.path)
    } catch {
      throw PerformanceDataError.unreadableResource(path: url.path, underlying: error)
    }
    let manifest: Manifest
    do {
      manifest = try JSONDecoder().decode(Manifest.self, from: data)
    } catch let error as DecodingError {
      if let format = try? JSONDecoder().decode(FormatOnly.self, from: data).format,
        !Self.supportedFormats.contains(format)
      {
        throw PerformanceDataError.unsupportedPackageFormat(
          package: directory.lastPathComponent,
          format: String(format)
        )
      }
      throw PerformanceDataError.unreadableResource(path: url.path, underlying: error)
    }
    try self.init(root: directory, manifest: manifest)
  }

  /// Reads a decoded manifest.
  ///
  /// - Parameter selectingUnextracted: Whether values the package marks unextracted may be selected,
  ///   so that the checks of the tables it holds for them can be run.
  init(root: URL, manifest: Manifest, selectingUnextracted: Bool = false) throws {
    guard Self.supportedFormats.contains(manifest.format) else {
      throw PerformanceDataError.unsupportedPackageFormat(
        package: manifest.aircraft.name,
        format: String(manifest.format)
      )
    }
    guard manifest.equationFormat == Self.supportedEquationFormat else {
      throw PerformanceDataError.unsupportedPackageFormat(
        package: manifest.aircraft.name,
        format: "equations \(manifest.equationFormat)"
      )
    }
    self.root = root
    aircraft = manifest.aircraft.name
    title = manifest.aircraft.title
    documents = manifest.documents
    configurations = manifest.configurations.mapValues(\.tables)
    configurationDocuments = manifest.configurations.mapValues {
      Set([$0.base] + $0.supplements)
    }
    variations = manifest.variations.reduce(into: [:]) { variations, element in
      variations[element.key] = Variation(
        name: element.key,
        entry: element.value,
        selectingUnextracted: selectingUnextracted
      )
    }
    let tables = try manifest.tables.sorted { $0.key < $1.key }.map { key, entry throws(Refusal) in
      try PackageTable(root: root, key: key, entry: entry)
    }
    self.tables = tables
    yesOrNo = Set(tables.filter(\.isBoolean).map(\.identity))
    tablesByIdentity = Dictionary(grouping: tables, by: \.identity)
    let modifiers = try manifest.modifiers.map { entry throws(Refusal) in try Modifier(entry) }
    self.modifiers = modifiers
    combinations = try manifest.combinations.map { entry throws(Refusal) in try Combination(entry) }
    interpolations = try (manifest.interpolations ?? []).map { entry throws(Refusal) in
      try Interpolation(entry)
    }
    solutions = try (manifest.solutions ?? []).map { entry throws(Refusal) in try Solution(entry) }
    units = Self.declaredUnits(manifest.tables.values, modifiers)
    let declaredLimits = try manifest.limits.map { entry throws(Refusal) in
      try PackageLimit(entry)
    }
    limits = try manifest.configurations.mapValues { entry throws(Refusal) in
      try entry.limits.map { index throws(Refusal) in
        guard declaredLimits.indices.contains(index) else {
          throw Refusal(
            .invalidPackage,
            "A configuration names limit \(index), which isn't declared"
          )
        }
        return declaredLimits[index]
      }
    }
    standardTemperature = try manifest.standardTemperature.map { entry throws(Refusal) in
      try Atmosphere.Definition(entry)
    }
    identities = Set(tables.map(\.identity))
      .union(modifiers.compactMap(\.produces))
      .union(combinations.map(\.produces))
      .union(solutions.map(\.produces))
  }

  /// Refuses inputs that give both senses of one quantity, such as a headwind and a tailwind.
  private static func refuseOpposed(_ inputs: [String: Double]) throws(Refusal) {
    for (first, second) in Vocabulary.opposed {
      if let a = inputs[first], let b = inputs[second], a != 0, b != 0 {
        throw Refusal(
          .invalid,
          "\(first) \(a.formatted) and \(second) \(b.formatted): a calculation gives at most one of \(first) and \(second) non-zero"
        )
      }
    }
  }

  /// Refuses values that aren't numbers, which no comparison or rule treats conservatively.
  private static func refuseUndefined(_ values: [String: Double]) throws(Refusal) {
    if let (name, _) = values.sorted(by: { $0.key < $1.key }).first(where: \.value.isNaN) {
      throw Refusal(.invalid, "\(name) is not a number")
    }
  }

  private static func declaredUnits(
    _ tables: some Sequence<Manifest.Table>,
    _ modifiers: [Modifier]
  ) -> [String: Set<String>] {
    var units = [String: Set<String>]()
    for table in tables {
      for input in table.inputs { units[input.name, default: []].insert(input.unit) }
    }
    for modifier in modifiers {
      if let driver = modifier.driver, let unit = driver.unit {
        units[driver.variable, default: []].insert(unit)
      }
    }
    return units
  }

  /// The unit the package declares for a variable, or nil when it declares none.
  func unit(_ name: String) throws(Refusal) -> String? {
    let units = self.units[name] ?? []
    guard units.count <= 1 else {
      throw Refusal(
        .invalidPackage,
        "The package declares \(name) in \(units.sorted()), so it can't be converted"
      )
    }
    return units.first
  }

  /// The named configuration, or the only one when no name is given.
  func configuration(_ name: String?) throws(Refusal) -> String {
    if name == nil, configurations.count == 1, let only = configurations.keys.first { return only }
    guard let name, configurations[name] != nil else {
      throw Refusal(
        .unknownSelection,
        "Choose a configuration from \(configurationNames), not \(name?.debugDescription ?? "none")"
      )
    }
    return name
  }

  /// The configurations whose source for the table's path is the table's document.
  func configurationsReading(_ table: PackageTable) -> [String] {
    configurations.filter { $0.value[table.path] == table.document }.map(\.key).sorted()
  }

  /// The table that gives `identity` in a configuration under a resolved selection, if any.
  func select(
    configuration: String,
    identity: String,
    selection: VariationValues,
    holds: ((PackageTable) throws(Refusal) -> Bool)? = nil
  ) throws(Refusal) -> PackageTable? {
    let sources = configurations[configuration] ?? [:]
    var candidates = [PackageTable]()
    for table in tablesByIdentity[identity] ?? []
    where sources[table.path] == table.document && matches(table.conditions, selection) {
      if let holds, !(try holds(table)) { continue }
      candidates.append(table)
    }
    guard candidates.count <= 1 else {
      throw Refusal(
        .ambiguousSelection,
        "\(identity): \(candidates.map(\.key)) all match \(selection.sorted { $0.key < $1.key })"
      )
    }
    return candidates.first
  }

  /// Computes an identity.
  ///
  /// - Parameters:
  ///   - identity: What to compute, e.g. `takeoff/ground-roll`.
  ///   - inputs: The user's inputs by variable name, in the units the package declares.
  ///   - choices: The chosen variation values; implications and baselines are added.
  ///   - configuration: The configuration, or nil when the package has only one.
  ///   - mode: How tables are read between printed values.
  ///   - modifiers: Whether to apply modifiers; without them a table gives its printed value.
  ///   - embodied: The airframe's embodied modifications, or nil when they aren't stated, in which case
  ///     every limit that might apply is enforced.
  ///   - given: Values to use for identities in place of the package's own.
  /// - Returns: The identity's value, in the unit its table declares.
  /// - Throws: A ``Refusal`` naming why the package gives no figure.
  public func evaluate(
    _ identity: String,
    inputs: [String: Double],
    choices: [String: String] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    embodied: Set<String>? = nil,
    given: [String: Double] = [:]
  ) throws(Refusal) -> Double {
    try evaluation(
      inputs: inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      modifiers: modifiers,
      embodied: embodied,
      given: given
    ).value(identity)
  }

  /// Computes a cumulative identity between two points, such as the time to climb between two
  /// altitudes.
  ///
  /// - Parameters:
  ///   - start: The inputs that differ at the segment's start.
  ///   - The other parameters are those of ``evaluate(_:inputs:choices:configuration:mode:modifiers:embodied:given:)``.
  /// - Throws: A ``Refusal`` naming why the package gives no figure.
  public func segment(
    _ identity: String,
    inputs: [String: Double],
    start: [String: Double],
    choices: [String: String] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    embodied: Set<String>? = nil,
    given: [String: Double] = [:]
  ) throws(Refusal) -> Double {
    let end = try evaluation(
      inputs: inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      modifiers: modifiers,
      embodied: embodied,
      given: given
    )
    try Self.refuseUndefined(start)
    let origin = end.restarted(inputs: inputs.merging(start) { $1 })
    return try end.segment(identity, origin: origin)
  }

  func evaluation(
    inputs: [String: Double],
    choices: VariationValues,
    configuration: String?,
    mode: ReadMode,
    modifiers: Bool,
    embodied: Set<String>?,
    given: [String: Double],
    reader: TableReader = .lookup,
    limits: LimitPolicy = .refuse
  ) throws(Refusal) -> Evaluation {
    try Self.refuseUndefined(inputs)
    try Self.refuseUndefined(given)
    try Self.refuseOpposed(inputs)
    return Evaluation(
      package: self,
      configuration: try self.configuration(configuration),
      selection: try Selection.resolve(variations, choices: choices),
      inputs: inputs,
      mode: mode,
      modifiers: modifiers,
      embodied: embodied,
      given: given,
      choices: choices,
      reader: reader,
      limitPolicy: limits
    )
  }

  private struct FormatOnly: Decodable {
    let format: Int
  }
}
