/// What a report's figures are described with: the configuration's axes and the runway's slope.
struct ReportContext: Sendable {
  private static let unpaved = RunwayState.grass.union([
    .soft, .earth, .wetGrass, .wetSoftGrass, .compactSnowUnpaved
  ])
  private static let covered = RunwayState.contaminants.union([.wetPaved, .wetGrass, .wetSoftGrass])

  var axes: [String: Variation] = [:]
  var variations: [VariationInfo] = []
  var isDownhill = false

  /// The unit of a derived gradient.
  var derivedUnit: PackageUnit { "percent" }

  /// The question a refusal asks, if it asks one.
  func question(asked refusal: Refusal?, of field: ReportField) -> ChoiceQuestion? {
    guard let refusal, case .choiceRequired(let axis, let values) = refusal.kind else { return nil }
    return ChoiceQuestion(
      axis: axis,
      label: variations.first { $0.axis == axis }?.description ?? axis.rawValue,
      values: inDeclaredOrder(Set(values), of: axis),
      message: refusal.message,
      fields: [field]
    )
  }

  func inDeclaredOrder(_ values: Set<AxisValue>, of axis: Axis) -> [AxisValue] {
    let declared = variations.first { $0.axis == axis }?.values.map(\.value) ?? []
    return declared.filter(values.contains) + values.subtracting(declared).sorted()
  }

  /// A contribution as a step of a breakdown, or nil where it changes nothing or has a limit that
  /// sets none.
  func adjustment(_ contribution: Contribution) -> PerformanceAdjustment? {
    guard let before = contribution.before, let after = contribution.after, before != after else {
      return nil
    }
    let name =
      switch contribution.source {
        case .modifier(let name, _, _, _), .combination(let name, _), .interpolation(let name, _),
          .solution(let name):
          name
      }
    return PerformanceAdjustment(
      kind: kind(of: contribution),
      identity: contribution.identity,
      name: name,
      label: contribution.label,
      before: before,
      after: after
    )
  }

  private func kind(of contribution: Contribution) -> PerformanceAdjustment.Kind {
    guard case .modifier(_, _, _, let driver) = contribution.source else { return .other }
    return driver.flatMap(kind(drivenBy:)) ?? kind(under: contribution.conditions, driver: driver)
  }

  private func kind(drivenBy driver: Variable) -> PerformanceAdjustment.Kind? {
    switch driver {
      case .headwind: .headwind
      case .tailwind: .tailwind
      case .slope: isDownhill ? .downhillSlope : .uphillSlope
      default: nil
    }
  }

  private func kind(under conditions: Choices, driver: Variable?) -> PerformanceAdjustment.Kind {
    let surface = states(under: conditions, on: .runwaySurface)
    let isUnpaved = !surface.isDisjoint(with: Self.unpaved)
    let contaminant = conditions.valuesByAxis[.runwayContamination]
    let isCovered = contaminant.map { $0 != dry(on: .runwayContamination) } ?? false
    if isUnpaved && (isCovered || !surface.isDisjoint(with: Self.covered)) {
      return .wetUnpavedSurface
    }
    if isCovered || driver == .depth || driver == .rwycc { return .contamination }
    if isUnpaved { return .unpavedSurface }
    if !surface.isDisjoint(with: Self.covered) { return .contamination }
    return conditions.valuesByAxis[.airConditioner] == nil ? .other : .airConditioner
  }

  private func states(under conditions: Choices, on axis: Axis) -> Set<RunwayState> {
    conditions[all: axis].reduce(into: []) {
      $0.formUnion(RunwayVocabulary.states(of: $1.rawValue, on: axis, among: axes))
    }
  }

  private func dry(on axis: Axis) -> ChosenValues? {
    axes[axis.rawValue]?.baseline.map { ChosenValues(AxisValue(rawValue: $0)) }
  }
}
