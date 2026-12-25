/// One manual a package was read from: a base manual or a supplement to one.
public struct DocumentInfo: Sendable, Hashable {
  /// The id that configurations and other documents name it by.
  public let id: String

  /// Its title.
  public let title: String

  /// Whether it is a base manual or a supplement.
  public let kind: Kind

  /// Its part number, as printed.
  public let partNumber: String

  /// Its revision, as printed.
  public let revision: String

  /// How it marks itself.
  public let status: DocumentStatus

  /// The ids of the bases a supplement applies to; empty when it names none.
  public let appliesTo: [String]

  /// The ids of the documents it can't be installed with.
  public let excludes: [String]

  /// Whether it is in every configuration of the bases it applies to.
  public let isAlways: Bool

  /// The airframes it is for, as clauses of which any one may hold; empty when it states none.
  public let effectivity: [EffectivityClause]

  /// The misprints in it that the package corrects.
  public let errata: [Erratum]

  /// Whether a document is a manual or a supplement to one.
  public enum Kind: String, Sendable, Hashable {
    /// A complete manual.
    case base

    /// One that amends a base, for a modification or an option.
    case supplement
  }
}

/// How a document marks itself.
public enum DocumentStatus: String, Sendable, Hashable {
  /// Approved by the authority.
  case approved

  /// Published but not approved, such as a manufacturer's own supplement.
  case unapproved

  /// A copy marked for information only, not for operation.
  case informationCopy = "information-copy"

  /// A draft or preliminary issue.
  case draft

  /// No copy was available to read how the document marks itself.
  case unverified
}

/// One clause of the airframes a document, variation value or limit is for.
public struct EffectivityClause: Sendable, Hashable {
  /// The clause in words: the manual's own, which is authoritative, or a summary of the other fields
  /// where the package is published without them. ``sources`` leads to the manual's.
  public let text: String

  /// Where the manual prints it.
  public let sources: [String]

  /// The model designations it names; empty when it names none.
  public let models: [String]

  /// The serial number ranges it names; empty when it names none.
  public let serials: [SerialRange]

  /// The model years it names; empty when it names none.
  public let modelYears: [YearRange]

  /// The modifications that must be embodied.
  public let requires: Set<ModificationID>

  /// The modifications that must not be embodied.
  public let excludes: Set<ModificationID>

  /// How a letter after a serial's number is read.
  public let serialSuffix: SerialSuffix
}

/// A range of serial numbers.
public struct SerialRange: Sendable, Hashable {
  /// The text before the number.
  public let prefix: String

  /// The first number in it.
  public let first: Int

  /// The last number in it, or nil when it has no end.
  public let last: Int?
}

/// A range of model years.
public struct YearRange: Sendable, Hashable {
  /// The first year in it.
  public let first: Int

  /// The last year in it, or nil when it has no end.
  public let last: Int?
}

/// How a letter after a serial number is read.
public enum SerialSuffix: String, Sendable, Hashable {
  /// It makes a different serial number, which no range of plain numbers contains.
  case significant

  /// The serial number reads as the one without it.
  case ignored
}

/// A misprint a package corrects.
public struct Erratum: Sendable, Hashable {
  /// The key of the table whose cell is corrected, if the misprint is in a table.
  public let table: String?

  /// The name of the modifier whose constant is corrected, if the misprint is in one.
  public let modifier: String?

  /// How far the corrected value can be relied on, where the erratum says.
  public let status: DataStatus?

  /// Why the printed value is wrong.
  public let reason: String

  /// Where the correction comes from.
  public let sources: [String]
}

/// A modification an airframe may embody.
public struct ModificationInfo: Sendable, Hashable {
  /// The id that effectivity clauses name it by.
  public let id: ModificationID

  /// What sort of modification it is, such as `sb`, `stc` or `kit`.
  public let kind: String

  /// Its title.
  public let title: String

  /// Where it is described.
  public let sources: [String]
}

/// A base manual with a set of supplements.
public struct ConfigurationInfo: Sendable, Hashable {
  /// Its name.
  public let id: ConfigurationID

  /// The id of its base manual.
  public let base: String

  /// The ids of its supplements.
  public let supplements: [String]
}

/// One axis as a configuration offers it: its baseline, labels and values, after the
/// configuration's overrides.
public struct VariationInfo: Sendable, Hashable {
  /// The axis.
  public let axis: Axis

  /// Whether it is chosen per calculation or fixed for an airframe.
  public let kind: AxisKind

  /// The value it takes when none is chosen, or nil when it has none.
  public let baseline: AxisValue?

  /// What the axis is.
  public let description: String

  /// Whether it holds several values at once.
  public let allowsMultiple: Bool

  /// Its values, in the order they are listed to a user.
  public let values: [VariationValueInfo]
}

/// Whether an axis is chosen per calculation or fixed for an airframe.
public enum AxisKind: String, Sendable, Hashable {
  /// Chosen for a flight, such as a flap setting.
  case operational

  /// Fixed for an airplane, such as its brakes.
  case equipment
}

/// One value of an axis, as a configuration offers it.
public struct VariationValueInfo: Sendable, Hashable {
  /// The value.
  public let value: AxisValue

  /// Its name in words, which need not be the manual's.
  public let label: String

  /// The values it implies on other axes.
  public let implies: [Axis: AxisValue]

  /// The airframes it is for, as clauses of which any one may hold; empty when it names none.
  public let effectivity: [EffectivityClause]
}

/// A result made of several identities.
public struct CompositeInfo: Sendable, Hashable {
  /// Its name.
  public let name: Identity

  /// How its parts make the result.
  public let kind: Kind

  /// Its name in words.
  public let label: String

  /// How a composite's parts make its result.
  public enum Kind: Sendable, Hashable {
    /// The result lies between two values.
    case range

    /// An indicated or calibrated airspeed is flown until a Mach number is reached.
    case schedule
  }
}
