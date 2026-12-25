extension Evaluation {
  /// The decimals a derived temperature or ISA deviation is rounded to.
  private static let derivedDecimals = 9

  func correctedInput(_ identity: String, name: String, pins: Pins) throws(Refusal)
    -> QualifiedValue
  {
    let read = try variableReading(name, pins: pins)
    var corrected = try run(
      inputModifiers(identity, name: name),
      start: read,
      pins: pins,
      until: nil
    )
    corrected.uncorrected = corrected.value == read.value ? nil : read.value
    return corrected
  }

  /// A variable's value: pinned, else produced by another identity, else the user's input, else derived.
  func variable(_ name: String, pins: Pins) throws(Refusal) -> Double {
    try variableReading(name, pins: pins).value
  }

  func variableReading(_ name: String, pins: Pins) throws(Refusal) -> QualifiedValue {
    record { $0.variablesRead.insert(name) }
    if isSupplied(name, pins: pins) { return try suppliedValue(name, pins: pins) }
    if let derivation = package.variables[name]?.derivation, isDerivable(name, pins: pins) {
      return try derived(name, derivation, pins: pins)
    }
    throw Refusal(missingInput: name)
  }

  func isSupplied(_ name: String, pins: Pins) -> Bool {
    pins[name] != nil || package.identityNames.contains(name) || inputs[name] != nil
  }

  private func suppliedValue(_ name: String, pins: Pins) throws(Refusal) -> QualifiedValue {
    if let pinned = pins[name] { return QualifiedValue(pinned) }
    if package.identityNames.contains(name) { return try reading(name, pins: pins) }
    guard let input = inputs[name] else {
      throw Refusal(missingInput: name)
    }
    return QualifiedValue(input)
  }

  /// Whether a variable has a derivation whose every source is supplied or derivable in turn, without
  /// deriving any variable from itself.
  func isDerivable(_ name: String, pins: Pins, visiting: Set<String> = []) -> Bool {
    guard let derivation = package.variables[name]?.derivation, !visiting.contains(name) else {
      return false
    }
    let visiting = visiting.union([name])
    return derivation.sources.allSatisfy {
      isSupplied($0, pins: pins) || isDerivable($0, pins: pins, visiting: visiting)
    }
  }

  private func derived(_ name: String, _ derivation: VariableDeclaration.Derivation, pins: Pins)
    throws(Refusal) -> QualifiedValue
  {
    var sources = [QualifiedValue]()
    for source in derivation.sources { sources.append(try variableReading(source, pins: pins)) }
    let value = try derivedValue(name, derivation, values: sources.map(\.value))
    return sources.reduce(QualifiedValue(value)) { $0.joined($1.contributions) }
  }

  private func derivedValue(
    _ name: String,
    _ derivation: VariableDeclaration.Derivation,
    values: [Double]
  )
    throws(Refusal) -> Double
  {
    do {
      switch derivation.rule {
        case .isaDeviation, .temperature:
          return try converted(name, derivation, values: values)
        case .relativeAngle:
          return Wind.relativeAngle(direction: values[0], heading: values[1])
        case .headwind:
          return try Wind.components(speed: values[0], angle: values[1]).headwind
        case .tailwind:
          return try Wind.components(speed: values[0], angle: values[1]).tailwind
        case .crosswind:
          return try Wind.components(speed: values[0], angle: values[1]).crosswind
        case .equal:
          return values[0]
      }
    } catch {
      throw Refusal(.invalid, "\(name) can't be derived: \(error.message)")
    }
  }

  /// An ISA deviation from a temperature and pressure altitude, or a temperature from an ISA deviation
  /// and pressure altitude, in the units the package declares, rounded so that one on a printed edge
  /// is read there.
  private func converted(
    _ name: String,
    _ derivation: VariableDeclaration.Derivation,
    values: [Double]
  )
    throws(Refusal) -> Double
  {
    let source = derivation.sources[0]
    let isDeviation = derivation.rule == .isaDeviation
    let temperatureName = isDeviation ? source : name
    let deviationName = isDeviation ? name : source
    let temperature = try requiredUnit([temperatureName, deviationName])
    let deviation = try requiredUnit([deviationName, temperatureName])
    let altitude = try requiredUnit([derivation.sources[1]])
    if isDeviation {
      return try Atmosphere.isaDeviation(
        temperature: values[0],
        altitude: values[1],
        temperatureUnit: temperature,
        altitudeUnit: altitude,
        deviationUnit: deviation,
        definition: package.standardTemperature
      )
      .rounded(decimals: Self.derivedDecimals)
    }
    return try Atmosphere.temperature(
      deviation: values[0],
      altitude: values[1],
      deviationUnit: deviation,
      altitudeUnit: altitude,
      temperatureUnit: temperature,
      definition: package.standardTemperature
    )
    .rounded(decimals: Self.derivedDecimals)
  }

  func requiredUnit(_ names: [String]) throws(Refusal) -> String {
    for name in names {
      if let unit = try package.unit(name) { return unit }
    }
    throw Refusal(
      .invalid,
      "The package declares no unit for \(names[0]), so it can't be converted"
    )
  }
}
