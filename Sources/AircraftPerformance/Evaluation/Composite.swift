extension PerformancePackage {
  /// The order the parts of a composite are computed in, so that where both ends of a range are
  /// refused, the low end's reason is given.
  private static let partOrder = ["low", "high", "airspeed", "mach"]

  private static func ordered(_ parts: [String: String]) -> [(String, String)] {
    let position = { (role: String) in partOrder.firstIndex(of: role) ?? partOrder.count }
    return parts.sorted { (position($0.key), $0.key) < (position($1.key), $1.key) }
      .map { ($0.key, $0.value) }
  }

  /// Each part's value by role, as `read` gives it for the part's identity.
  ///
  /// A range needs both of its parts. A part of a schedule, such as its airspeed or its Mach number,
  /// is nil where the package has no data for it; one whose inputs lie outside its tables refuses the
  /// whole composite.
  ///
  /// - Throws: The ``Refusal`` of a part the composite needs, or one of kind
  ///   ``Refusal/Kind/noData`` when no part has a value.
  static func parts<Part>(
    of composite: Manifest.Composite,
    read: (String) throws(Refusal) -> Part
  ) throws(Refusal) -> [String: Part?] {
    var parts = [String: Part?]()
    var reasons = [String]()
    for (role, identity) in ordered(composite.parts) {
      do throws(Refusal) {
        parts[role] = .some(try read(identity))
      } catch {
        guard composite.kind == .schedule, error.isWithoutData else { throw error }
        parts.updateValue(nil, forKey: role)
        reasons.append(error.message)
      }
    }
    guard reasons.count < composite.parts.count else {
      throw Refusal(.noData, "\(composite.name) has no part: \(reasons.joined(separator: "; "))")
    }
    return parts
  }

  /// The composite a package defines by a name.
  func composite(named name: String) throws(Refusal) -> Manifest.Composite {
    guard let composite = compositeEntries.first(where: { $0.name == name }) else {
      throw Refusal(.invalid, "The package defines no composite \(name)")
    }
    return composite
  }

  /// Computes each part of a composite, such as the two ends of a range of airspeeds, by its role,
  /// as ``parts(of:read:)`` gives them.
  ///
  /// - Parameters:
  ///   - name: The composite, e.g. `climb/speed-climb-range`.
  ///   - The other parameters are those of ``read(_:inputs:choices:configuration:mode:modifiers:airframe:given:preference:limits:)``.
  /// - Throws: A ``Refusal`` naming why the package gives no figure for a part it needs, or for any
  ///   part of a schedule.
  func readComposite(
    _ name: String,
    inputs: [String: Double],
    choices: [String: VariationChoice] = [:],
    configuration: String? = nil,
    mode: ReadMode = .interpolate,
    modifiers: Bool = true,
    airframe: Airframe = Airframe(),
    given: [String: Double] = [:],
    preference: TableReaderPreference,
    limits: LimitPolicy = .warn
  ) throws(Refusal) -> [String: Reading?] {
    let composite = try composite(named: name)
    // What refuses the whole calculation, such as the airframe, isn't a part's want of data.
    _ = try evaluation(
      inputs: inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      modifiers: modifiers,
      airframe: airframe,
      given: given
    )
    return try Self.parts(of: composite) { identity throws(Refusal) in
      try read(
        identity,
        inputs: inputs,
        choices: choices,
        configuration: configuration,
        mode: mode,
        modifiers: modifiers,
        airframe: airframe,
        given: given,
        preference: preference,
        limits: limits
      )
    }
  }
}
