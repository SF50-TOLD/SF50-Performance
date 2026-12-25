/// Maps a neutral runway description to the values an aircraft declares for its runway axes.
///
/// It never substitutes one condition for another. Where the aircraft declares nothing that covers
/// the condition, it refuses. Where it declares several values, or only values that cover part of the
/// condition, and has data for one of them, it asks for a choice.
///
/// On turf, an aircraft that reads no runway condition code takes a wet code as wet grass, as
/// ``Contamination/wetRunway`` is, and its figures carry the value taken as
/// ``Figure/assumedRunwayValue``. A code below wet's is never wet grass: it is refused where the
/// manual has data for that, which would understate it. Any code is left out where nothing describes
/// it.
///
/// Pass the ``RunwayResolution`` to a ``Calculation``, which warns beside every figure the condition
/// didn't change as asked.
public struct RunwayConditionResolver: Sendable {
  /// A resolver.
  public init() {}

  /// The values and inputs that describe a runway to an aircraft.
  ///
  /// - Parameters:
  ///   - surface: What the runway is made of.
  ///   - contamination: What is on it; nil for a dry runway.
  ///   - phase: The phase whose figures will be computed, which decides what is worth asking.
  ///   - aircraft: The airplane.
  ///   - given: The values the caller has chosen, among them answers to earlier questions. One that
  ///     covers the whole condition is taken, and one that covers part of it where the caller would be
  ///     asked for a value; elsewhere the aircraft's own value takes its place. A surface that is
  ///     another runway's is passed over, as grass when dry is for wet grass, and any other value that
  ///     doesn't cover what is asked for is no match.
  /// - Returns: The resolution, or a ``Refusal``: ``Refusal/Kind/choiceRequired(axis:values:)`` to
  ///   ask the caller, or ``Refusal/Kind/noData`` where the aircraft has nothing for the runway.
  public func resolve(
    surface: SurfaceType,
    contamination: Contamination?,
    phase: Phase,
    for aircraft: Aircraft,
    given: Choices = [:]
  ) -> Result<RunwayResolution, Refusal> {
    Result { () throws(Refusal) in
      try RunwaySearch(surface: surface, phase: phase, aircraft: aircraft, given: given)
        .resolution(of: contamination)
    }
  }
}

/// A runway as one aircraft describes it, for one phase's figures.
public struct RunwayResolution: Sendable, Hashable {
  /// The values that describe the runway, but for those the caller gave. One on an axis the caller
  /// gave another value on takes its place in a ``Calculation``.
  public let choices: Choices

  /// The contaminant's depth, or the runway condition code where the aircraft reads it, a dry
  /// runway's included.
  public let inputs: Inputs

  /// The values that describe the runway, ``choices`` and those the caller gave.
  let picks: Choices

  /// The condition the figures are for, as the caller gave it; nil for a dry runway.
  private(set) var condition: Contamination?

  /// The runway axes' values for the same surface when dry.
  let dryChoices: Choices

  /// The inputs that say the runway is dry.
  let dryInputs: Inputs

  /// Whether the package's lengths for the surface when dry are those for the condition too.
  var dryCoversCondition = false

  /// The value taken for a runway condition code without asking, if one was.
  private(set) var assumed: AssumedRunwayValue?

  /// The values that set the runway apart from the same surface when dry: none where the aircraft
  /// has none for the condition.
  var conditionChoices: Choices {
    Choices(picks.valuesByAxis.filter { dryChoices.valuesByAxis[$0.key] != $0.value })
  }

  /// Whether the condition is a code that neither the values nor the inputs tell the aircraft.
  var leavesConditionOut: Bool {
    condition?.rwyCC != nil && conditionChoices.valuesByAxis.isEmpty && inputs[.rwycc] == nil
  }

  /// Whether the runway is grass whose condition code nothing tells the aircraft.
  var leavesCodeOnGrassOut: Bool {
    leavesConditionOut
      && dryChoices[.runwaySurface].map { RunwayVocabulary.isGrass($0.rawValue) } == true
  }

  /// A wet runway's resolution as the one of the code that says it is wet.
  func reported(as code: Contamination, assuming value: AssumedRunwayValue?) -> Self {
    var resolution = self
    resolution.condition = code
    resolution.assumed = value
    return resolution
  }
}
