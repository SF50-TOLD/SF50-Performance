/// One airframe flying one configuration of a package.
public struct Aircraft: Hashable, Sendable {
  /// The data it is computed from.
  public let package: PerformancePackage

  /// The base manual and supplements it flies under.
  public let configuration: ConfigurationID

  /// What is known of the airframe.
  public let airframe: Airframe

  /// Values of equipment axes, fixed for the airframe.
  public let equipment: Choices

  /// The package's name for the aircraft type.
  public var title: String { package.title }

  /// The base document, then the supplements in manifest order.
  public var documents: [DocumentInfo] {
    let documents = package.documents
    guard let info = package.configurations.first(where: { $0.id == configuration }) else {
      return []
    }
    return ([info.base] + info.supplements).compactMap { id in documents.first { $0.id == id } }
  }

  /// Every identity this configuration can give.
  public var identities: Set<Identity> {
    Set(dataflow().identities.map(Identity.init(rawValue:)))
  }

  /// One airframe in a configuration of a package.
  ///
  /// A configuration the airframe may not fly is accepted, and its figures refuse as
  /// ``Refusal/Kind/ineffectiveSelection``.
  ///
  /// - Throws: A ``Refusal`` of kind ``Refusal/Kind/unknownSelection`` for a configuration,
  ///   equipment axis or value the package lacks, or an operational axis given as equipment.
  public init(
    package: PerformancePackage,
    configuration: ConfigurationID,
    airframe: Airframe = .unstated,
    equipment: Choices = [:]
  ) throws(Refusal) {
    _ = try package.configuration(configuration.rawValue)
    try Self.refuseUnknown(
      equipment,
      among: package.declaredVariations(in: configuration.rawValue)
    )
    self.package = package
    self.configuration = configuration
    self.airframe = airframe
    self.equipment = equipment
  }

  /// The configurations this airframe may fly, sorted.
  public static func candidates(in package: PerformancePackage, for airframe: Airframe)
    -> [ConfigurationID]
  {
    package.configurations.map(\.id).filter {
      package.refusal(of: $0.rawValue, on: airframe) == nil
    }
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.package === rhs.package && lhs.configuration == rhs.configuration
      && lhs.airframe == rhs.airframe && lhs.equipment == rhs.equipment
  }

  private static func refuseUnknown(_ equipment: Choices, among axes: [String: Variation])
    throws(Refusal)
  {
    for (axis, chosen) in equipment.valuesByAxis.sorted(by: { $0.key < $1.key }) {
      guard let variation = axes[axis.rawValue], variation.isEquipment else {
        throw Refusal(
          .unknownSelection,
          "No equipment axis \(axis.rawValue.debugDescription) in the configuration"
        )
      }
      _ = try variation.chosen(chosen.variationChoice)
    }
  }

  /// The phase's principal identities this configuration gives, else every identity of the phase
  /// it gives.
  public func principalIdentities(of phase: Phase) -> Set<Identity> {
    dataflow().principalIdentities(of: phase)
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(package))
    hasher.combine(configuration)
    hasher.combine(airframe)
    hasher.combine(equipment)
  }

  /// A walk over the configuration's declarations that a reader's calculations use, or with none
  /// named, either's.
  func dataflow(for reader: TableReader? = nil) -> Dataflow {
    Dataflow(
      package: package,
      configuration: configuration.rawValue,
      airframe: airframe,
      reader: reader
    )
  }
}
