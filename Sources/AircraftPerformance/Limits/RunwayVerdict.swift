import Foundation

/// Judges a takeoff or landing on the figures checked against its runway.
struct RunwayVerdict: SearchTrial {
  private static let weights: Set<Variable> = [
    .weight, .takeoffWeight, .rampWeight, .zeroFuelWeight
  ]
  private static let temperatures: Set<Variable> = [.temperature, .isaDeviation]
  private static let winds: Set<Variable> = [
    .headwind, .tailwind, .crosswind, .windSpeed, .windAngle, .windDirection, .gustFactor
  ]
  private static let elevations: Set<Variable> = [.airportElevation, .altitude]

  /// The limit weights' constraints by what their quantity names, the first match counting.
  private static let limitWeightConstraints: [(String, BindingConstraint)] = [
    ("climb", .climbLimitWeight), ("brake-energy", .brakeEnergyLimitWeight),
    ("field-length", .fieldLength), ("distance", .fieldLength), ("obstacle", .obstacleClearance)
  ]

  /// The obstacle's name among the checks.
  private static let obstacle = "obstacle"

  /// The figures judged.
  let checked: CheckedFigures

  let finding: TrialFinding

  let failures: [SearchCheck: SearchBinding]

  let unchecked: Set<SearchCheck>

  /// The input whose want is all that leaves the governing length without a value, once every
  /// choice is made.
  let lackedInput: String?

  /// The statuses of the figures judged.
  var statuses: Set<DataStatus> { checked.statuses }

  /// Whether a figure judged was read at the edge of its data or beyond it.
  var reliesOnOffscaleData: Bool {
    checked.figures.contains { $0.isOutsideData || !$0.held.isEmpty }
  }

  init(_ checked: CheckedFigures, _ request: RunwayRequest) {
    let (requirement, compared) = RunwayChecks(request: request).check(checked)
    let violations =
      Self.exceededLimits(checked) + Self.exceededWeights(compared) + Self.missingLengths(checked)
      + Self.overruns(compared) + Self.unmetClimbs(compared)
    self.checked = checked
    failures = Dictionary(violations.map { ($0.check, $0.binding) }) { first, _ in first }
    unchecked = checked.unchecked.union(Self.uncheckedObstacle(compared))
      .subtracting(violations.map(\.check))
    let isAsking = checked.isAsking(requirement)
    lackedInput = isAsking ? nil : checked.governing.figure?.refusal?.missingInput
    finding =
      if isAsking || lackedInput != nil {
        .asks
      } else if let binding = violations.first?.binding {
        .fails(binding, hasLengths: Self.missingLengths(checked).isEmpty)
      } else {
        .passes
      }
  }

  private static func exceededLimits(_ checked: CheckedFigures) -> [Violation] {
    checked.figures
      .flatMap(\.exceeded)
      .filter { !$0.isUndetermined }
      .map { exceedance in
        let (rank, constraint) = classify(Variable(rawValue: exceedance.variable))
        return (rank, Violation(exceedance.name, constraint, name: exceedance.name))
      }
      .enumerated()
      .sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }
      .map(\.element.1)
  }

  private static func classify(_ variable: Variable) -> (rank: Int, BindingConstraint) {
    if weights.contains(variable) { return (0, .structuralLimit) }
    if temperatures.contains(variable) { return (1, .temperatureLimit) }
    if winds.contains(variable) { return (2, .windLimit) }
    if elevations.contains(variable) { return (3, .elevationLimit) }
    return (4, .operatingLimit)
  }

  /// The limit weights the weight is above, from the lowest.
  private static func exceededWeights(_ compared: [PerformanceNote]) -> [Violation] {
    compared
      .compactMap { note -> (identity: Identity, limit: Measurement<UnitMass>)? in
        guard case let .weightAboveLimitWeight(identity, _, limit) = note.kind else { return nil }
        return (identity, limit)
      }
      .sorted { $0.limit < $1.limit }
      .map { identity, _ in
        let quantity = identity.quantity ?? ""
        let constraint = limitWeightConstraints.first { quantity.contains($0.0) }?.1
        return Violation(
          identity.rawValue,
          constraint ?? .structuralLimit,
          name: identity.rawValue
        )
      }
  }

  /// No length at all, or a governing length the aircraft defines and has no figure for. The runway
  /// condition code is named where the length isn't given by it.
  private static func missingLengths(_ checked: CheckedFigures) -> [Violation] {
    let governing = checked.governing
    let isMissing =
      governing.measurement == nil
      && (governing.figure != nil || checked.run.measurement == nil)
    guard isMissing else { return [] }
    let isForWantOfCode = governing.noConditionLength?.1 == .notByConditionCode
    return [
      Violation("lengths", .AFMData, name: isForWantOfCode ? Variable.rwycc.rawValue : nil)
    ]
  }

  /// A run or governing length longer than its runway, then an accelerate-stop distance.
  private static func overruns(_ compared: [PerformanceNote]) -> [Violation] {
    let fields = compared.compactMap { note -> ReportField? in
      guard case .lengthExceedsAvailable(let length, _, _) = note.kind else { return nil }
      return length.field
    }
    let (stops, lengths) = (
      fields.filter { $0 == .accelerateStopDistance },
      fields.filter { $0 != .accelerateStopDistance }
    )
    return lengths.map { Violation($0.rawValue, .fieldLength) }
      + stops.map { Violation($0.rawValue, .accelerateStop) }
  }

  private static func unmetClimbs(_ compared: [PerformanceNote]) -> [Violation] {
    compared.compactMap { note in
      switch note.kind {
        case .obstacleWithinTakeoffDistance, .insufficientClimbGradient:
          Violation(obstacle, .obstacleClearance)
        case .doesNotMeetGoAroundGradient:
          Violation(ReportField.meetsGoAroundClimbGradient.rawValue, .goAroundClimbGradient)
        default: nil
      }
    }
  }

  /// The obstacle, where the climb over it can't be judged.
  private static func uncheckedObstacle(_ compared: [PerformanceNote]) -> Set<SearchCheck> {
    let isUnchecked = compared.contains {
      if case .obstacleNotChecked = $0.kind { true } else { false }
    }
    return isUnchecked ? [SearchCheck(name: obstacle)] : []
  }

  private struct Violation {
    let check: SearchCheck
    let binding: SearchBinding

    init(_ check: String, _ constraint: BindingConstraint, name: String? = nil) {
      self.check = SearchCheck(name: check)
      binding = SearchBinding(constraint: constraint, name: name)
    }
  }
}

extension CheckedFigures {
  /// What the aircraft defines and gives no value for here: an operating limit, a limit weight, the
  /// run or accelerate-stop distance beside the governing length, or the go-around answer.
  fileprivate var unchecked: Set<SearchCheck> {
    let limits = figures.flatMap(\.exceeded).filter(\.isUndetermined).map(\.name)
    let weights =
      limitWeights
      .filter { $0.standing == .unavailable }
      .map(\.figure.identity.rawValue)
    let lengths = [run, accelerateStop].compactMap(\.self)
      .filter { $0.figure != nil && $0.measurement == nil }
      .map(\.field.rawValue)
    let answers = [goAround].compactMap(\.self)
      .filter { $0.identity != nil && !$0.value.isAnswer }
      .map(\.field.rawValue)
    return Set((limits + weights + lengths + answers).map(SearchCheck.init(name:)))
  }

  /// Whether a figure that decides the verdict waits for a choice: a length, the gradient an
  /// obstacle requires, or the go-around answer.
  fileprivate func isAsking(_ requirement: ClimbRequirement?) -> Bool {
    let lengths = [run, governing, accelerateStop].compactMap(\.self)
    if lengths.contains(where: { $0.question != nil }) { return true }
    if case .gradient = requirement, climb?.gradient.question != nil { return true }
    if case .choiceRequired = goAround?.figure?.refusal?.kind { return true }
    return false
  }
}

extension Value<Bool> {
  fileprivate var isAnswer: Bool {
    if case .value = self { return true }
    return false
  }
}
