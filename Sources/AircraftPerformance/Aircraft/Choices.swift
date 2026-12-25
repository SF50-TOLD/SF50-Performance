/// The value or values chosen on one axis.
public struct ChosenValues: Hashable, Sendable, Codable, ExpressibleByStringLiteral,
  ExpressibleByArrayLiteral
{
  /// The chosen values.
  public let values: Set<AxisValue>

  /// The value, when exactly one is chosen.
  public var only: AxisValue? { values.count == 1 ? values.first : nil }

  var variationChoice: VariationChoice {
    only.map { .one($0.rawValue) } ?? .several(values.sorted().map(\.rawValue))
  }

  /// Several values, for an axis that holds them at once.
  public init(_ values: Set<AxisValue>) {
    self.values = values
  }

  /// One value.
  public init(_ value: AxisValue) {
    self.init([value])
  }

  /// The one value a package spells as the literal.
  public init(stringLiteral value: String) {
    self.init(AxisValue(rawValue: value))
  }

  /// Several values, for an axis that holds them at once.
  public init(arrayLiteral elements: AxisValue...) {
    self.init(Set(elements))
  }

  /// Decodes one value, or an array of several.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(AxisValue.self) {
      self.init(value)
    } else {
      self.init(Set(try container.decode([AxisValue].self)))
    }
  }

  /// Encodes one value by itself, and several as an array.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    if let only {
      try container.encode(only)
    } else {
      try container.encode(values.sorted())
    }
  }
}

/// Chosen variation values by axis.
public struct Choices: Hashable, Sendable, Codable, ExpressibleByDictionaryLiteral {
  /// Each chosen axis's values; an axis with none chosen isn't named.
  public private(set) var valuesByAxis: [Axis: ChosenValues]

  var evaluatorChoices: [String: VariationChoice] {
    Dictionary(
      uniqueKeysWithValues: valuesByAxis.map { ($0.key.rawValue, $0.value.variationChoice) }
    )
  }

  /// Choices of the values given, leaving out an axis given none.
  public init(_ valuesByAxis: [Axis: ChosenValues] = [:]) {
    self.valuesByAxis = valuesByAxis.filter { !$0.value.values.isEmpty }
  }

  /// Each axis's values, a later one replacing an earlier for the same axis.
  public init(dictionaryLiteral elements: (Axis, ChosenValues)...) {
    self.init(Dictionary(elements) { $1 })
  }

  /// Decodes a dictionary of each axis's values.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    self.init(try container.decode([Axis: ChosenValues].self))
  }

  init(_ values: VariationValues) {
    self.init(
      Dictionary(
        uniqueKeysWithValues: values.map {
          (Axis(rawValue: $0.key), ChosenValues(AxisValue(rawValue: $0.value)))
        }
      )
    )
  }

  init(_ selection: ResolvedSelection) {
    self.init(
      Dictionary(
        uniqueKeysWithValues: selection.map {
          (Axis(rawValue: $0.key), ChosenValues(Set($0.value.map(AxisValue.init(rawValue:)))))
        }
      )
    )
  }

  /// Encodes a dictionary of each axis's values.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(valuesByAxis)
  }

  /// These choices with `other`'s added, `other` winning axis by axis.
  public func merging(_ other: Self) -> Self {
    Self(valuesByAxis.merging(other.valuesByAxis) { $1 })
  }

  /// These choices without those on some axes.
  func removing(_ axes: Set<Axis>) -> Self {
    Self(valuesByAxis.filter { !axes.contains($0.key) })
  }

  /// The one value on an axis; nil when none or several are chosen. Setting it replaces the axis's
  /// values.
  public subscript(axis: Axis) -> AxisValue? {
    get { valuesByAxis[axis]?.only }
    set { valuesByAxis[axis] = newValue.map { ChosenValues($0) } }
  }

  /// Every value chosen on an axis. Setting it replaces them.
  public subscript(all axis: Axis) -> Set<AxisValue> {
    get { valuesByAxis[axis]?.values ?? [] }
    set { valuesByAxis[axis] = newValue.isEmpty ? nil : ChosenValues(newValue) }
  }
}
