public import Foundation

extension PerformancePackage {
  /// The manuals it was read from, sorted by id.
  public var documents: [DocumentInfo] { metadata.documents }

  /// The modifications an airframe may embody, sorted by id.
  public var modifications: [ModificationInfo] { metadata.modifications }

  /// Its configurations, sorted by id.
  public var configurations: [ConfigurationInfo] { metadata.configurations }

  /// The results it makes of several identities.
  public var composites: [CompositeInfo] { metadata.composites }

  /// Every identity a table, modifier, combination or solution defines.
  public var identities: Set<Identity> { Set(identityNames.map(Identity.init(rawValue:))) }

  /// Every model designation an effectivity clause names, sorted, for a model picker.
  public var models: [String] { metadata.models }

  /// The axes a configuration has, after its overrides, sorted by axis; none for a configuration
  /// the package lacks.
  public func variations(in configuration: ConfigurationID) -> [VariationInfo] {
    metadata.variations[configuration] ?? []
  }

  /// The unit an input is given in, or nil for a variable the package doesn't read.
  public func unit(of variable: Variable) -> PackageUnit? {
    guard let declaration = variables[variable.rawValue], declaration.role == .input else {
      return nil
    }
    return declaration.units.first.map(PackageUnit.init(rawValue:))
  }

  /// The unit a measurement of an input converts through, or nil for a variable the package doesn't
  /// read or one given as a plain number.
  public func dimension(of variable: Variable) -> Dimension? {
    unit(of: variable).flatMap { dimension(of: variable.rawValue, in: $0) }
  }

  /// The unit a value of a variable or an identity converts through, where it is stated in `unit`.
  func dimension(of name: String, in unit: PackageUnit) -> Dimension? {
    unit.dimension ?? (slopes.contains(name) ? unit.slope : nil)
  }
}
