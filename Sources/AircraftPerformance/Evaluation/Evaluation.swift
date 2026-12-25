/// One calculation: a configuration, a resolved selection and the user's inputs.
///
/// This is a port of Data-Extraction's reference evaluator (`evaluate.py`). Copies made for an
/// interpolation's ends, a combination's `under` values or a solution share or reset the caches as the
/// reference evaluator does.
struct Evaluation {
  let package: PerformancePackage
  let configuration: String
  var selection: ResolvedSelection
  var inputs: [String: Double]
  var mode: ReadMode
  var modifiers: Bool
  let airframe: Airframe
  let given: [String: Double]
  var choices: [String: VariationChoice]
  /// The variation values resolved from the user's own choices, which a combination's `under` values
  /// leave as they are.
  let requested: ResolvedSelection
  /// Whether a combination's `under` values are in place of the user's own choices, even the same
  /// ones, so that limits on a variation axis aren't checked.
  var isSubstituted = false
  var results = Box<[ResultKey: QualifiedValue]>([:])
  var active = Box<Set<ActiveKey>>([])
  var enforced = Box<Set<EnforcedKey>>([])
  /// What each of ``results`` was computed from.
  var traces = Box<[ResultKey: Trace]>([:])
  /// The traces of the reads in progress, outermost first, which the copies of a calculation share.
  var frames = Box([Trace()])
  var unbounded = Set<String>()
  var reader = TableReader.lookup
  var readings = Box(EquationReadings())
  /// The equation to shift, to find how far a figure depends on it. One that answers yes or no isn't
  /// shifted.
  var shift: EquationShift?
  var limitPolicy = LimitPolicy.refuse
  /// The runway axes whose values nothing tells, the selection's being those of another runway. Under
  /// ``LimitPolicy/warn``, a limit that depends on one isn't judged.
  var openRunwayAxes = Set<String>()
  /// The limits this calculation was found beyond under ``LimitPolicy/warn``.
  var exceeded = Box<[LimitExceedance]>([])
  /// The variables read in checking limits.
  var variablesChecked = Box<Set<String>>([])

  /// This calculation with every table interpolated, as modifiers' value tables are read.
  var interpolating: Self {
    guard mode != .interpolate else { return self }
    var copy = self
    copy.mode = .interpolate
    return copy
  }

  /// This calculation recording on its own what it reads and which limits it is beyond, for a read
  /// made to find a value rather than to give it. What it computes and checks isn't kept
  /// for this calculation.
  var detached: Self {
    var copy = self
    copy.results = Box(results.value)
    copy.enforced = Box(enforced.value)
    copy.traces = Box(traces.value)
    copy.frames = Box([Trace()])
    copy.readings = Box(EquationReadings())
    copy.exceeded = Box([])
    copy.variablesChecked = Box([])
    return copy
  }

  init(
    package: PerformancePackage,
    configuration: String,
    selection: ResolvedSelection,
    inputs: [String: Double],
    mode: ReadMode,
    modifiers: Bool,
    airframe: Airframe,
    given: [String: Double],
    choices: [String: VariationChoice],
    reader: TableReader = .lookup,
    limitPolicy: LimitPolicy = .refuse
  ) {
    self.package = package
    self.configuration = configuration
    self.selection = selection
    self.inputs = inputs
    self.mode = mode
    self.modifiers = modifiers
    self.airframe = airframe
    requested = selection
    self.given = given
    self.choices = choices
    self.reader = reader
    self.limitPolicy = limitPolicy
  }

  /// This calculation at other inputs, with fresh caches.
  func restarted(inputs: [String: Double]) -> Self {
    var copy = self
    copy.inputs = inputs
    copy.resetCaches()
    return copy
  }

  mutating func resetCaches() {
    results = Box([:])
    active = Box([])
    enforced = Box([])
    traces = Box([:])
  }
}

/// The key of a computed result: an identity, its pins, its last stage, and how tables are read.
struct ResultKey: Hashable {
  let identity: String
  let pins: Pins
  let until: Int?
  let mode: ReadMode
  let reader: TableReader
}

/// The key of a limit check already made.
struct EnforcedKey: Hashable {
  let identity: String
  let mode: ReadMode
}

/// The key of an evaluation in progress: its result's key and the selection it runs under, which a
/// combination's `under` values change while sharing the evaluations in progress.
struct ActiveKey: Hashable {
  let result: ResultKey
  let selection: ResolvedSelection
}

/// A mutable value shared by the copies of an ``Evaluation`` that share it.
final class Box<Value> {
  var value: Value

  init(_ value: Value) { self.value = value }
}
