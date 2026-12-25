/// Why a package gives no figure for a calculation.
///
/// A package refuses rather than substitute a figure it doesn't give: every refusal names the reason
/// in ``message`` and classifies it in ``kind``.
public struct Refusal: Error, Hashable, Sendable, CustomStringConvertible {
  /// What kind of refusal this is.
  public let kind: Kind

  /// Why the calculation was refused, naming the table, input or limit involved.
  public let message: String

  /// The variable the calculation lacks a value for, when that is why it was refused. Its ``kind``
  /// is then ``Kind/invalid``.
  public let missingInput: String?

  /// The input that lay outside what the package prints, or a correction is published for, when one
  /// input is why the calculation was refused. Its ``kind`` is then ``Kind/outsideEnvelope(_:)``.
  ///
  /// It describes the refusal that ``message`` words, and takes no part in comparing refusals.
  public private(set) var outsideInput: OutsideInput?

  /// The ``message``.
  public var description: String { message }

  /// Whether the refusal is for want of data: no table gives the figure, the inputs lie outside
  /// every table that does, or the package refuses it under the selection or airframe.
  public var isWantOfData: Bool {
    switch kind {
      case .outsideEnvelope, .noData, .unsupportedSelection, .unextractedSelection,
        .ineffectiveSelection:
        true
      default: false
    }
  }

  /// Whether no table gives the figure, or the package refuses it, at any value of the inputs.
  var isWithoutData: Bool { isWantOfData && !kind.isOutsideEnvelope }

  /// Whether the refusal is of the choices themselves, a configuration's name among them, which
  /// other choices cure.
  public var isSelection: Bool {
    switch kind {
      case .unknownSelection, .contradictorySelection, .ambiguousSelection, .unselected,
        .choiceRequired:
        true
      default: false
    }
  }

  /// Whether the package declares the refusal, or the airframe the refused selection, rather than a
  /// table lacking the figure.
  var isDeclared: Bool {
    switch kind {
      case .unsupportedSelection, .unextractedSelection, .ineffectiveSelection: true
      default: false
    }
  }

  init(_ kind: Kind, _ message: String, outsideInput: OutsideInput? = nil) {
    self.kind = kind
    self.message = message
    missingInput = nil
    self.outsideInput = outsideInput
  }

  /// The refusal of a calculation that lacks a value for a variable.
  init(missingInput name: String) {
    kind = .invalid
    message = "The calculation needs an input \(name.debugDescription)"
    missingInput = name
    outsideInput = nil
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.kind == rhs.kind && lhs.message == rhs.message && lhs.missingInput == rhs.missingInput
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(kind)
    hasher.combine(message)
    hasher.combine(missingInput)
  }

  /// The refusal, its ``outsideInput`` saying what value was given where corrections changed it.
  func giving(_ uncorrected: [String: Double]) -> Self {
    var refusal = self
    refusal.outsideInput?.given = outsideInput.flatMap { uncorrected[$0.variable] }
    return refusal
  }

  /// The refusal, naming its ``outsideInput`` only where that is one of the package's input
  /// variables, which the caller gives or the package derives from what the caller gives, rather than
  /// a value the package computes.
  func namingInputVariables(of package: PerformancePackage) -> Self {
    guard let outsideInput, !package.isInput(outsideInput.variable) else {
      return self
    }
    var refusal = self
    refusal.outsideInput = nil
    return refusal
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

    /// A configuration, variation axis or value the package doesn't have, or no configuration named
    /// where the package has several.
    case unknownSelection

    /// Two choices that fix one axis to different values.
    case contradictorySelection

    /// A value the manual permits but publishes no data for.
    case unsupportedSelection

    /// A value the package holds no data for, though the manual may publish some.
    case unextractedSelection

    /// A value or configuration no airframe, or not the one stated, can have.
    case ineffectiveSelection

    /// A figure that depends on variation axes the selection leaves unset.
    case unselected(axes: [String])

    /// An axis the caller has to choose, with the values offered. The message says which of them an
    /// operating limit prohibits.
    case choiceRequired(axis: Axis, values: [AxisValue])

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

  /// An input that lies beyond a printed value or a correction's limit.
  public struct OutsideInput: Hashable, Sendable {
    /// The input's name.
    public let variable: String

    /// The value the table or correction was to be read for, in the package's unit for the input: the
    /// calculation's, or what the package's corrections make of it.
    public let value: Double

    /// The printed value, or the correction's limit, nearest ``value``, in the same unit.
    public let nearest: Double

    /// The side of ``nearest`` the value lies on: below or above.
    public let side: Side

    /// The calculation's value, in the same unit, where the package's corrections changed it to
    /// ``value``.
    public internal(set) var given: Double?
  }
}

extension Refusal.Kind {
  var isOutsideEnvelope: Bool {
    if case .outsideEnvelope = self { return true }
    return false
  }
}
