/// One clause of the airframes a document, variation value or limit is for.
typealias Effectivity = Manifest.Effectivity

extension Effectivity {
  /// Every modification id the clause names.
  var modifications: Set<String> { Set(requires).union(excludes) }

  /// The clause a limit's `requires` and `excludes` make, naming nothing else.
  init(requiring requires: [String], excluding excludes: [String]) {
    self.init(
      text: "",
      sources: [],
      models: [],
      serials: [],
      modelYears: [],
      requires: requires,
      excludes: excludes,
      serialSuffix: ""
    )
  }

  /// Each field the clause names, and whether the airframe meets it, or nil where the airframe
  /// doesn't state the field.
  func judged(_ airframe: Airframe) -> [(field: String, isMet: Bool?)] {
    var found = [(field: String, isMet: Bool?)]()
    if !models.isEmpty {
      found.append(("model", airframe.model.map(models.contains)))
    }
    if !serials.isEmpty {
      found.append(("serial number", airframe.serial.map(namesSerial)))
    }
    if !modelYears.isEmpty {
      found.append(("model year", airframe.modelYear.map(namesModelYear)))
    }
    if !modifications.isEmpty {
      found.append(("embodied modifications", airframe.embodied.map(namesModifications)))
    }
    return found
  }

  /// Whether nothing stated of the airframe contradicts the clause.
  func admits(_ airframe: Airframe) -> Bool {
    judged(airframe).allSatisfy { $0.isMet != false }
  }

  /// Whether every field the clause names is stated of the airframe and holds.
  func definitelyHolds(_ airframe: Airframe) -> Bool {
    judged(airframe).allSatisfy { $0.isMet == true }
  }

  private func namesSerial(_ serial: String) -> Bool {
    serials.contains { $0.contains(serial, ignoringSuffix: serialSuffix == "ignored") }
  }

  private func namesModelYear(_ year: Int) -> Bool {
    modelYears.contains { $0.first <= year && year <= ($0.last ?? .max) }
  }

  private func namesModifications(_ embodied: Set<ModificationID>) -> Bool {
    let names = Set(embodied.map(\.rawValue))
    return Set(requires).isSubset(of: names) && names.isDisjoint(with: excludes)
  }
}

extension Effectivity.SerialRange {
  /// Whether a serial starts with the range's prefix and its number lies in the range. A letter
  /// after the number makes it a serial no range contains, unless suffixes are ignored.
  func contains(_ serial: String, ignoringSuffix: Bool) -> Bool {
    guard serial.hasPrefix(prefix) else { return false }
    let rest = serial.dropFirst(prefix.count)
    let digits = rest.prefix { $0.isASCII && $0.isNumber }
    let suffix = rest.dropFirst(digits.count)
    guard suffix.allSatisfy({ $0.isASCII && $0.isLetter }), suffix.isEmpty || ignoringSuffix,
      let number = Int(digits)
    else { return false }
    return first <= number && number <= (last ?? .max)
  }
}

extension [Effectivity] {
  /// What the clauses say, for a message.
  var wording: String {
    var seen = Set<String>()
    let distinct = map(\.text).filter { seen.insert($0).inserted }
    return distinct.joined(separator: " or ")
  }

  /// Whether clauses of which any one may hold let the airframe through: one admits it, or there
  /// are none.
  func admit(_ airframe: Airframe) -> Bool {
    isEmpty || contains { $0.admits(airframe) }
  }
}
