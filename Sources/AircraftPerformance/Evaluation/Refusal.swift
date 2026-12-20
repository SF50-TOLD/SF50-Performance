/// Why a package gives no figure for a calculation.
///
/// A package refuses rather than substitute a figure it doesn't give: every refusal names the reason
/// in ``message`` and classifies it in ``kind``.
public struct Refusal: Error, Hashable, Sendable, CustomStringConvertible {
  /// What kind of refusal this is.
  public let kind: Kind

  /// Why the calculation was refused, naming the table, input or limit involved.
  public let message: String

  public var description: String { message }

  /// Whether the refusal is for want of data: no table gives the figure, or the inputs lie outside
  /// every table that does.
  public var isWantOfData: Bool {
    switch kind {
      case .outsideEnvelope, .noData: true
      default: false
    }
  }

  /// Whether the refusal is of the choices themselves, before any table is read.
  public var isSelection: Bool {
    switch kind {
      case .unknownSelection, .contradictorySelection, .unsupportedSelection, .unextractedSelection,
        .ambiguousSelection:
        true
      default: false
    }
  }

  init(_ kind: Kind, _ message: String) {
    self.kind = kind
    self.message = message
  }

  /// What kind of refusal a ``Refusal`` is.
  public enum Kind: Hashable, Sendable {
    /// An input outside the values a table prints, or the limits a correction is published for, or on a
    /// cell the table leaves blank.
    case outsideEnvelope(Side)

    /// A selection the package publishes no table for.
    case noData

    /// A calculation beyond an operating limit that bounds it.
    case limit(name: String)

    /// A variation axis or value the package doesn't have.
    case unknownSelection

    /// Two choices that fix one axis to different values.
    case contradictorySelection

    /// A value the manual permits but publishes no data for.
    case unsupportedSelection

    /// A value the manual publishes data for that the package doesn't hold.
    case unextractedSelection

    /// A selection more than one declaration matches.
    case ambiguousSelection

    /// A calculation that can't be evaluated: an input is missing, opposed inputs are both given, or
    /// the declarations can't be evaluated.
    case invalid

    /// A package whose declarations this reader can't use.
    case invalidPackage
  }

  /// Which side of the printed values an input outside the envelope lies on.
  public enum Side: Hashable, Sendable {
    /// Below the least printed value, or the correction's lower limit.
    case below

    /// Above the greatest printed value, or the correction's upper limit.
    case above

    /// Within the printed values but where the table prints nothing usable: a blank cell, a value
    /// between a printed limit and none, or a correction that would take away all of a figure.
    case within
  }
}
