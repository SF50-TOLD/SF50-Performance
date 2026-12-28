public import Foundation
import Synchronization

/// A format 3 data package: one aircraft type's documents, configurations, variations and the
/// declarations that compute its figures.
///
/// A package is read from its directory, which holds `manifest.json`, each document's CSVs and each
/// configuration's `regressions/`. Tables are read when first looked up. <doc:SupplyingData>
/// describes what is in one.
public final class PerformancePackage: Sendable {
  /// The package formats this reader reads.
  public static let supportedFormats: Set<Int> = [3]

  /// The features beyond a format's core that this reader implements.
  public static let supportedFeatures: Set<String> = [
    "combination-documents", "cumulative-bands", "embodied-selection", "extrapolation-uncertainty",
    "gradient-unit", "multiple-selection", "reader-rules", "result-limits", "segment-ends",
    "segment-start-bounds", "selection-limits", "solution-corrections", "strict-limits",
    "true-airspeed", "undirected-inputs", "unset-equipment-limits"
  ]

  /// The equation format this reader reads.
  public static let supportedEquationFormat = "1.0"

  /// The aircraft type's identifier, which is the name of the package's directory.
  public let id: AircraftTypeID

  /// The aircraft type's name, to show the user.
  public let title: String

  /// The package directory.
  public let root: URL

  let configurationTables: [String: [String: String]]
  let configurationDocuments: [String: Set<String>]
  let variationsByName: [String: Variation]
  let configurationVariations: [String: [String: Variation]]
  let refusals: [String: [PackageRefusal]]
  let compositeEntries: [Manifest.Composite]
  let tables: [PackageTable]
  let modifiers: [Modifier]

  /// The modifiers by what they give: the identity a modifier produces, else its target.
  let modifiersByResult: [String: [Modifier]]

  /// What each of ``tables`` reads, in their order, shared by the configurations' indexes.
  let tableDeclarations: [Dataflow.Declaration]

  /// What each of ``modifiers`` reads, in their order, shared by the configurations' indexes.
  let modifierDeclarations: [Dataflow.Declaration]
  let combinations: [Combination]
  let interpolations: [Interpolation]
  let solutions: [Solution]
  let variables: [String: VariableDeclaration]
  let limits: [String: [PackageLimit]]
  let configurationNotes: [String: [ConfigurationNote]]
  let standardTemperature: Atmosphere.Definition?

  /// The power of the distance beyond a table that its equation's error grows with, or nil where the
  /// package doesn't say how it grows.
  let uncertaintyExponent: Double?
  let documentEntries: [String: Manifest.Document]
  let modificationEntries: [String: Manifest.Modification]

  /// Whether some declaration applies to one reader's calculations alone.
  let hasReaderRules: Bool

  /// The names of ``identities``.
  let identityNames: Set<String>

  let metadata: PackageMetadata

  /// The identities whose tables answer yes or no, so that between printed values each is the lesser.
  let yesOrNo: Set<String>

  /// The names whose percentages are slopes: the runway's, the climb gradients, and what is produced
  /// from them.
  let slopes: Set<String>

  private let tablesByIdentity: [String: [PackageTable]]
  private let identityUnits: [String: Set<String>]
  let loadedEquations = Mutex<[String: PackageEquation]>([:])
  let loadedResiduals = Mutex<[String: Residual]?>(nil)
  let dataflowIndexes = Mutex<[DataflowIndex.Key: DataflowIndex]>([:])
  let printedNumbers = Mutex<[String: [Double]]?>(nil)

  /// The package's configuration names.
  var configurationNames: [String] { configurationTables.keys.sorted() }

  /// Reads the package in `directory`.
  ///
  /// - Throws: ``PerformanceDataError/missingResource(path:)`` where the directory holds no manifest,
  ///   ``PerformanceDataError/unsupportedPackageFormat(package:format:)`` for a format this reader
  ///   doesn't read, ``PerformanceDataError/unsupportedPackageFeatures(package:features:)`` for a
  ///   package using features it doesn't implement,
  ///   ``PerformanceDataError/unreadableResource(path:underlying:)`` for a manifest it can't read or
  ///   decode, and a ``Refusal`` of kind ``Refusal/Kind/invalidPackage`` for declarations it can't
  ///   use.
  public convenience init(directory: URL) throws {
    let manifest = try Self.readManifest(Manifest.self, in: directory)
    try self.init(root: directory, manifest: manifest)
  }

  /// Reads a decoded manifest, without its `unextracted` refusals where `refusingUnextracted` is
  /// false, so that the checks of the tables it holds where one applies can be run.
  init(root: URL, manifest: Manifest, refusingUnextracted: Bool = true) throws {
    try Self.refuseUnreadable(manifest)
    self.root = root
    id = AircraftTypeID(rawValue: manifest.aircraft.name)
    title = manifest.aircraft.title
    documentEntries = manifest.documents
    modificationEntries = manifest.modifications ?? [:]
    configurationTables = manifest.configurations.mapValues(\.tables)
    configurationDocuments = manifest.configurations.mapValues {
      Set([$0.base] + $0.supplements)
    }
    let variations = try Self.variations(of: manifest)
    variationsByName = variations
    let configurationVariations = manifest.configurations.compactMapValues { configuration in
      configuration.variations.map { overrides in Self.overridden(variations, by: overrides) }
    }
    self.configurationVariations = configurationVariations
    metadata = try PackageMetadata(manifest: manifest) {
      configurationVariations[$0] ?? variations
    }
    refusals = try Self.refusals(of: manifest, refusingUnextracted: refusingUnextracted)
    compositeEntries = manifest.composites ?? []
    let variables = try Self.variables(of: manifest)
    self.variables = variables
    let tables = try Self.tables(of: manifest, root: root, variables: variables)
    self.tables = tables
    tableDeclarations = tables.map { Dataflow.Declaration($0) }
    yesOrNo = Set(tables.filter(\.isBoolean).map(\.identity))
    tablesByIdentity = Dictionary(grouping: tables, by: \.identity)
    let modifiers = try manifest.modifiers.map { entry throws(Refusal) in try Modifier(entry) }
    self.modifiers = modifiers
    modifierDeclarations = modifiers.map { Dataflow.Declaration($0) }
    modifiersByResult = Dictionary(grouping: modifiers) { $0.produces ?? $0.target }
    combinations = try manifest.combinations.map { entry throws(Refusal) in try Combination(entry) }
    hasReaderRules =
      modifiers.contains { $0.reader != nil } || combinations.contains { $0.reader != nil }
      || refusals.values.joined().contains { $0.reader != nil }
    interpolations = try (manifest.interpolations ?? []).map { entry throws(Refusal) in
      try Interpolation(entry)
    }
    solutions = try (manifest.solutions ?? []).map { entry throws(Refusal) in try Solution(entry) }
    limits = try Self.limits(of: manifest)
    configurationNotes = try Self.notes(of: manifest)
    standardTemperature = try manifest.standardTemperature.map { entry throws(Refusal) in
      try Atmosphere.Definition(entry)
    }
    uncertaintyExponent = try Self.uncertaintyExponent(of: manifest)
    identityNames = Set(tables.map(\.identity))
      .union(modifiers.compactMap(\.produces))
      .union(combinations.map(\.produces))
      .union(solutions.map(\.produces))
    let identityUnits = Self.units(
      tables: tables,
      modifiers: modifiers,
      combinations: combinations,
      solutions: solutions,
      variables: variables
    )
    self.identityUnits = identityUnits
    slopes = Self.slopes(
      tables: tables,
      modifiers: modifiers,
      combinations: combinations,
      solutions: solutions,
      units: identityUnits
    )
  }

  static func manifestURL(in directory: URL) -> URL {
    directory.appending(path: "manifest.json")
  }

  /// Decodes `content` from the manifest in `directory`, once its format and features are known to
  /// be ones this reader reads.
  static func readManifest<Content: Decodable>(_ content: Content.Type, in directory: URL) throws
    -> Content
  {
    let url = manifestURL(in: directory)
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch CocoaError.fileReadNoSuchFile {
      throw PerformanceDataError.missingResource(path: url.path)
    } catch {
      throw PerformanceDataError.unreadableResource(path: url.path, underlying: error)
    }
    try refuseUnreadable(data, package: directory.lastPathComponent)
    do {
      return try JSONDecoder().decode(content, from: data)
    } catch {
      throw PerformanceDataError.unreadableResource(path: url.path, underlying: error)
    }
  }

  private static func variations(of manifest: Manifest) throws(Refusal) -> [String: Variation] {
    var variations = [String: Variation]()
    for (name, entry) in manifest.variations.sorted(by: { $0.key < $1.key }) {
      variations[name] = try Variation(name: name, entry: entry)
    }
    return variations
  }

  private static func overridden(
    _ variations: [String: Variation],
    by overrides: [String: Manifest.VariationOverride]
  ) -> [String: Variation] {
    Dictionary(
      uniqueKeysWithValues: variations.compactMap { name, variation in
        guard let override = overrides[name] else { return (name, variation) }
        return variation.overridden(by: override).map { (name, $0) }
      }
    )
  }

  private static func variables(of manifest: Manifest) throws(Refusal) -> [String:
    VariableDeclaration]
  {
    var variables = [String: VariableDeclaration]()
    for (name, entry) in manifest.variables.sorted(by: { $0.key < $1.key }) {
      variables[name] = try VariableDeclaration(name: name, entry: entry)
    }
    return variables
  }

  private static func tables(
    of manifest: Manifest,
    root: URL,
    variables: [String: VariableDeclaration]
  ) throws(Refusal) -> [PackageTable] {
    try manifest.tables.sorted { $0.key < $1.key }.map { key, entry throws(Refusal) in
      try PackageTable(
        root: root,
        key: key,
        entry: entry,
        variables: variables,
        errata: manifest.documents[String(key.prefix { $0 != "/" })]?.errata ?? []
      )
    }
  }

  private static func uncertaintyExponent(of manifest: Manifest) throws(Refusal) -> Double? {
    guard manifest.features.contains("extrapolation-uncertainty") else { return nil }
    guard let exponent = manifest.extrapolationUncertainty?.exponent, exponent > 0 else {
      throw Refusal(
        .invalidPackage,
        "The manifest's extrapolation_uncertainty gives no exponent above zero"
      )
    }
    return exponent
  }

  /// Each configuration's notes.
  private static func notes(of manifest: Manifest) throws(Refusal)
    -> [String: [ConfigurationNote]]
  {
    let declared = manifest.notes.map { ConfigurationNote($0) }
    return try manifest.configurations.mapValues { entry throws(Refusal) in
      try entries(at: entry.notes, of: declared, named: "note")
    }
  }

  /// Each configuration's limits.
  private static func limits(of manifest: Manifest) throws(Refusal) -> [String: [PackageLimit]] {
    let declared = try manifest.limits.map { entry throws(Refusal) in try PackageLimit(entry) }
    return try manifest.configurations.mapValues { entry throws(Refusal) in
      try entries(at: entry.limits, of: declared, named: "limit")
    }
  }

  /// Each configuration's refusals.
  private static func refusals(of manifest: Manifest, refusingUnextracted: Bool) throws(Refusal)
    -> [String: [PackageRefusal]]
  {
    let declared = try manifest.refusals.map { entry throws(Refusal) in try PackageRefusal(entry) }
    return try manifest.configurations.mapValues { entry throws(Refusal) in
      try entries(at: entry.refusals, of: declared, named: "refusal")
        .filter { refusingUnextracted || $0.kind != .unextracted }
    }
  }

  /// The declarations a configuration names by their positions.
  private static func entries<Entry>(at positions: [Int], of declared: [Entry], named kind: String)
    throws(Refusal) -> [Entry]
  {
    try positions.map { index throws(Refusal) in
      guard declared.indices.contains(index) else {
        throw Refusal(
          .invalidPackage,
          "A configuration names \(kind) \(index), which isn't declared"
        )
      }
      return declared[index]
    }
  }

  /// Refuses a manifest whose format, or a feature it uses, this reader doesn't read, looking at the
  /// rest only once the format is known. One that states neither readably is left for decoding the
  /// whole to refuse.
  private static func refuseUnreadable(_ data: Data, package: String)
    throws(PerformanceDataError)
  {
    let decoder = JSONDecoder()
    guard let header = try? decoder.decode(Manifest.Header.self, from: data) else { return }
    try refuseUnsupported(format: header.format, package: package)
    guard let list = try? decoder.decode(Manifest.FeatureList.self, from: data) else { return }
    try refuseUnsupported(features: list.features, package: package)
  }

  /// Refuses a decoded manifest whose format, equation format or features this reader doesn't read.
  private static func refuseUnreadable(_ manifest: Manifest) throws(PerformanceDataError) {
    let package = manifest.aircraft.name
    try refuseUnsupported(format: String(manifest.format), package: package)
    try refuseUnsupported(features: manifest.features, package: package)
    guard manifest.equationFormat == supportedEquationFormat else {
      throw .unsupportedPackageFormat(
        package: package,
        format: "equations \(manifest.equationFormat)"
      )
    }
  }

  private static func refuseUnsupported(format: String, package: String)
    throws(PerformanceDataError)
  {
    guard supportedFormats.map(String.init).contains(format) else {
      throw .unsupportedPackageFormat(package: package, format: format)
    }
  }

  private static func refuseUnsupported(features: [String], package: String)
    throws(PerformanceDataError)
  {
    let unsupported = Set(features).subtracting(supportedFeatures)
    guard unsupported.isEmpty else {
      throw .unsupportedPackageFeatures(package: package, features: unsupported.sorted())
    }
  }

  /// Refuses values that aren't numbers, which no comparison or rule treats conservatively.
  private static func refuseUndefined(_ values: [String: Double]) throws(Refusal) {
    if let (name, _) = values.sorted(by: { $0.key < $1.key }).first(where: \.value.isNaN) {
      throw Refusal(.invalid, "\(name) is not a number")
    }
  }

  /// The one unit an identity's tables, modifiers, combinations and solutions give it, or nil when
  /// they give it several or none.
  func identityUnit(_ identity: String) -> String? {
    guard let units = identityUnits[identity], units.count == 1 else { return nil }
    return units.first
  }

  /// The unit the package declares for a variable, or nil when it declares none.
  func unit(_ name: String) throws(Refusal) -> String? {
    let units = variables[name]?.units ?? []
    guard units.count <= 1 else {
      throw Refusal(
        .invalidPackage,
        "The package declares \(name) in \(units), so it can't be converted"
      )
    }
    return units.first
  }

  /// The named configuration, or the only one when no name is given.
  func configuration(_ name: String?) throws(Refusal) -> String {
    if name == nil, configurationTables.count == 1, let only = configurationTables.keys.first {
      return only
    }
    guard let name, configurationTables[name] != nil else {
      throw Refusal(
        .unknownSelection,
        "Choose a configuration from \(configurationNames), not \(name?.debugDescription ?? "none")"
      )
    }
    return name
  }

  /// The configurations whose source for the table's path is the table's document.
  func configurationsReading(_ table: PackageTable) -> [String] {
    configurationTables.filter { $0.value[table.path] == table.document }.map(\.key).sorted()
  }

  /// The table that gives `identity` in a configuration under a resolved selection, if any.
  ///
  /// `holds` says whether a table's tests hold for the calculation, so that one that applies takes the
  /// place of those it supersedes. Without it, tables are selected by their conditions alone, which
  /// don't say where one does.
  func select(
    configuration: String,
    identity: String,
    selection: ResolvedSelection,
    holds: ((PackageTable) throws(Refusal) -> Bool)? = nil
  ) throws(Refusal) -> PackageTable? {
    let sources = configurationTables[configuration] ?? [:]
    var candidates = [PackageTable]()
    for table in tablesByIdentity[identity] ?? []
    where sources[table.path] == table.document && matches(table.conditions, selection) {
      if let holds, !(try holds(table)) { continue }
      candidates.append(table)
    }
    if holds != nil {
      let superseded = Set(candidates.flatMap(\.supersedes))
      candidates.removeAll { superseded.contains($0.key) }
    }
    guard candidates.count <= 1 else {
      throw Refusal(
        .ambiguousSelection,
        "\(identity): \(candidates.map(\.key)) all match \(selection.listed)"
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
  ///   - airframe: What is known of the airframe. Its embodied modifications choose the equipment
  ///     values that follow them, a configuration or value for other airframes is refused, and
  ///     whatever it leaves unstated might be anything, so a limit that depends on it is enforced.
  ///   - given: Values to use for identities in place of the package's own.
  /// - Returns: The identity's value, in the unit its table declares.
  /// - Throws: A ``Refusal`` naming why the package gives no figure.
  func evaluate(
    _ identity: String,
    inputs: [String: Double],
    choices: [String: VariationChoice] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    airframe: Airframe = Airframe(),
    given: [String: Double] = [:]
  ) throws(Refusal) -> Double {
    try evaluation(
      inputs: inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      modifiers: modifiers,
      airframe: airframe,
      given: given
    ).reading(identity).value
  }

  /// Computes a cumulative identity between two points, such as the time to climb between two
  /// altitudes.
  ///
  /// - Parameters:
  ///   - inputs: The inputs at the segment's end, the higher altitude of a climb or a descent.
  ///   - start: Every input at the segment's start, including those it shares with the end. Unlike
  ///     the end's, they aren't refused for giving the wind both ways or a headwind and a tailwind.
  ///   - The other parameters are those of ``evaluate(_:inputs:choices:configuration:mode:modifiers:airframe:given:)``.
  /// - Throws: A ``Refusal`` naming why the package gives no figure.
  func segment(
    _ identity: String,
    inputs: [String: Double],
    start: [String: Double],
    choices: [String: VariationChoice] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    airframe: Airframe = Airframe(),
    given: [String: Double] = [:]
  ) throws(Refusal) -> Double {
    let end = try evaluation(
      inputs: inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      modifiers: modifiers,
      airframe: airframe,
      given: given
    )
    return try end.segment(identity, origin: try origin(of: end, inputs: start)).value
  }

  /// The calculation at the start of a segment that ends at `end`.
  func origin(of end: Evaluation, inputs: [String: Double]) throws(Refusal) -> Evaluation {
    try Self.refuseUndefined(inputs)
    return end.restarted(inputs: inputs)
  }

  /// Refuses inputs that give both senses of one quantity, such as a headwind and a tailwind.
  private func refuseOpposed(_ inputs: [String: Double]) throws(Refusal) {
    for (name, variable) in variables.sorted(by: { $0.key < $1.key }) {
      guard let other = variable.opposes, let a = inputs[name], let b = inputs[other], a != 0,
        b != 0
      else { continue }
      throw Refusal(
        .invalid,
        "\(name) \(a.formatted) and \(other) \(b.formatted): a calculation gives at most one of \(name) and \(other) non-zero"
      )
    }
  }

  func evaluation(
    inputs: [String: Double],
    choices: [String: VariationChoice],
    configuration: String?,
    mode: ReadMode,
    modifiers: Bool,
    airframe: Airframe,
    given: [String: Double],
    reader: TableReader = .lookup,
    limits: LimitPolicy = .refuse
  ) throws(Refusal) -> Evaluation {
    try Self.refuseUndefined(inputs)
    try Self.refuseUndefined(given)
    try refuseOpposed(inputs)
    try Wind.refuseGivenTwice(inputs)
    let configuration = try self.configuration(configuration)
    let selection = try resolve(choices, configuration: configuration, airframe: airframe).values
    try refuseAirframe(airframe, configuration: configuration, selection: selection)
    return Evaluation(
      package: self,
      configuration: configuration,
      selection: selection,
      inputs: inputs,
      mode: mode,
      modifiers: modifiers,
      airframe: airframe,
      given: given,
      choices: choices,
      reader: reader,
      limitPolicy: limits
    )
  }
}
