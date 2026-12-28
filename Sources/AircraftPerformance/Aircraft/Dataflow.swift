/// Static walks over a configuration's declarations: what an identity is computed from, found
/// without inputs and without evaluating anything.
///
/// It caches what it finds, so one serves a single question and isn't kept. The declarations it walks
/// are the configuration's ``DataflowIndex``, which is.
final class Dataflow {
  let package: PerformancePackage
  let configuration: String
  let airframe: Airframe

  /// The one reader whose calculations it is of, or nil for those of either.
  let reader: TableReader?

  /// One for each reader that some declaration sets apart, where this is of either's calculations.
  private(set) lazy var byReader: [Dataflow] =
    reader == nil && package.hasReaderRules
    ? [.lookup, .equation].map {
      Dataflow(package: package, configuration: configuration, airframe: airframe, reader: $0)
    } : []

  private let index: DataflowIndex
  private var selections = [[String: VariationChoice]: Selection?]()
  var data = [DataKey: Bool]()

  var axes: [String: Variation] { index.axes }
  var ineffective: Set<AxisPair> { index.ineffective }
  var tables: [String: [PackageTable]] { index.tables }
  var producers: [String: [Declaration]] { index.producers }
  var corrections: [String: [Declaration]] { index.corrections }
  var interpolations: [String: [Declaration]] { index.interpolations }
  var identities: Set<String> { index.identities }

  init(
    package: PerformancePackage,
    configuration: String,
    airframe: Airframe,
    reader: TableReader? = nil
  ) {
    self.package = package
    self.configuration = configuration
    self.airframe = airframe
    self.reader = package.hasReaderRules ? reader : nil
    index = package.dataflowIndex(of: configuration, for: self.reader)
  }

  /// The phase's principal identities the configuration gives, else every identity of the phase it
  /// gives.
  func principalIdentities(of phase: Phase) -> Set<Identity> {
    let principal = phase.principalIdentities.filter { identities.contains($0.rawValue) }
    if !principal.isEmpty { return Set(principal) }
    return Set(identities.map(Identity.init(rawValue:)).filter { $0.phase == phase })
  }

  /// The configuration's resolution of chosen values on the airframe, or nil when they have none.
  func resolution(of choices: [String: VariationChoice]) -> Selection? {
    if let known = selections[choices] { return known }
    let selection = try? package.resolve(
      choices,
      configuration: configuration,
      airframe: airframe
    )
    selections.updateValue(selection, forKey: choices)
    return selection
  }

  func selection(of choices: [String: VariationChoice]) -> ResolvedSelection? {
    resolution(of: choices)?.values
  }

  /// The selection without the baselines of some axes, which a walk leaves open.
  func selection(of choices: [String: VariationChoice], opening axes: Set<String>)
    -> ResolvedSelection?
  {
    guard !axes.isEmpty else { return selection(of: choices) }
    return resolution(of: choices).map { selection in
      selection.values.filter {
        selection.origins[$0.key] != .baseline || !axes.contains($0.key)
      }
    }
  }

  /// The values of an axis the airframe may have, in declared order.
  func possibleValues(of axis: String) -> [String] {
    (axes[axis]?.values ?? [])
      .filter { value in
        !ineffective.contains(AxisPair(axis: axis, value: value.name))
          && value.effectivity.admit(airframe)
      }
      .map(\.name)
  }

  func offers(_ value: String, on axis: String) -> Bool {
    axes[axis]?.valueNames.contains(value) == true
  }
}
