/// What a user chooses on a variation axis: one value, or a list of them on an axis that holds
/// several at once. A string or array literal writes either.
enum VariationChoice: Sendable, Hashable {
  /// One value of the axis.
  case one(String)

  /// Values held at once, on an axis that allows several.
  case several([String])
}

extension VariationChoice: ExpressibleByStringLiteral, ExpressibleByArrayLiteral {
  /// One value.
  init(stringLiteral value: String) {
    self = .one(value)
  }

  /// Values held at once.
  init(arrayLiteral elements: String...) {
    self = .several(elements)
  }
}
