import Foundation

/// One search of an aircraft's runway axes for the values that describe a runway.
struct RunwaySearch {
  /// The runway condition code of a dry runway.
  private static let dryCode: UInt8 = 6

  /// The runway condition code of a wet runway, which on turf is wet grass. Those below it are of
  /// snow, slush, ice or a runway that is slippery when wet.
  private static let wetCode: UInt8 = 5

  /// The axes that describe a condition. The first with a value for it is the one that does.
  private static let conditionAxes = [Axis.runwayContamination, .runwaySurface]

  private let surface: SurfaceType
  private let aircraft: Aircraft
  private let dataflow: Dataflow
  private let identities: [String]
  private var given: Choices

  /// The axes asked about, and answered in ``given`` to try what an answer leads to.
  private var answered: Set<Axis> = []

  private var isTurf: Bool { surface.isTurf }

  private var dryStates: Set<RunwayState> { isTurf ? RunwayState.grass : [.paved] }

  private var hasSurfaceAxis: Bool { has(.runwaySurface) }

  /// Whether the aircraft takes a runway condition code from the user.
  private var readsCode: Bool {
    aircraft.package.variables[Variable.rwycc.rawValue]?.role == .input
  }

  /// The inputs that say a runway is dry.
  private var dryInputs: Inputs { readsCode ? inputs(code: Self.dryCode) : Inputs() }

  /// The texture of a paved runway, where the aircraft has a value for it.
  private var texture: [Axis: AxisValue] {
    guard !isTurf else { return [:] }
    let value = surface.isGroovedOrPFC ? RunwayVocabulary.grooved : RunwayVocabulary.smooth
    guard dataflow.possibleValues(of: Axis.runwayTexture.rawValue).contains(value.rawValue) else {
      return [:]
    }
    return [.runwayTexture: value]
  }

  /// Whether the aircraft has a value for wet grass.
  private var describesWetGrass: Bool {
    Self.conditionAxes.contains { !covering([.wetGrass], on: $0).isEmpty }
  }

  /// Whether the manual has data for wet grass, on some grass, for the phase asked about: held by the
  /// package, or declared as not extracted.
  private var isWetGrassInManual: Bool {
    covering(dryStates, on: .runwaySurface).contains { grass in
      var search = self
      search.given[.runwaySurface] = grass
      return Self.conditionAxes.contains { axis in
        search.covering([.wetGrass], on: axis).contains {
          search.hasData($0, on: axis) || search.isUnextracted($0, on: axis)
        }
      }
    }
  }

  /// This search without a chosen surface that says nothing of a wet one on turf: grass alone when
  /// dry, or another runway's.
  private var passingOverDrySurface: Self {
    guard isTurf, let chosen = given[.runwaySurface] else { return self }
    let covered = covered(by: chosen, on: .runwaySurface)
    guard !covered.contains(.wetGrass),
      covered.isSubset(of: dryStates) || covered.isDisjoint(with: dryStates)
    else { return self }
    var search = self
    search.given[.runwaySurface] = nil
    return search
  }

  private var noData: Refusal {
    Refusal(
      .noData,
      "\(aircraft.title) has no data for this surface and condition on a \(surface.rawValue) runway"
    )
  }

  init(surface: SurfaceType, phase: Phase, aircraft: Aircraft, given: Choices) {
    self.surface = surface
    self.aircraft = aircraft
    self.given = given
    // The runway's values are the ones the manual describes it by, whichever reader uses them.
    dataflow = aircraft.dataflow(for: .lookup)
    identities = dataflow.principalIdentities(of: phase).map(\.rawValue).sorted()
  }

  /// The runway's resolution, or a question with only the answers that lead to one. Where no answer
  /// does, there is no data for a condition, and a code on pavement is left out.
  func resolution(of contamination: Contamination?) throws(Refusal) -> RunwayResolution {
    do {
      return try found(for: contamination)
    } catch {
      guard case let .choiceRequired(axis, values) = error.kind, !answered.contains(axis) else {
        throw error
      }
      let leading = values.filter { leads($0, on: axis, to: contamination) }
      if !leading.isEmpty { throw question(axis, leading) }
      guard case .rwyCC = contamination, !isTurf else { throw noData }
      let dry = try dryPicks()
      return resolution(dry, dry: dry, condition: contamination)
    }
  }

  private func found(for contamination: Contamination?) throws(Refusal) -> RunwayResolution {
    switch contamination {
      case .none: try dryResolution(on: nil, inputs: dryInputs)
      case .rwyCC(let code): try resolution(ofCode: code)
      case .some(let condition): try resolution(ofCondition: condition)
    }
  }

  /// Whether answering a question with a value resolves the runway, or leads to a question on another
  /// axis that does.
  private func leads(_ value: AxisValue, on axis: Axis, to contamination: Contamination?) -> Bool {
    var search = self
    search.given[axis] = value
    search.answered.insert(axis)
    do {
      _ = try search.resolution(of: contamination)
      return true
    } catch {
      guard case .choiceRequired(let next, _) = error.kind else { return false }
      return !search.answered.contains(next)
    }
  }

  /// The dry runway's values, for a condition they don't describe or for none.
  private func dryResolution(on condition: Contamination?, inputs: Inputs = Inputs())
    throws(Refusal) -> RunwayResolution
  {
    let dry = try dryPicks()
    return resolution(dry, dry: dry, condition: condition, inputs: inputs)
  }

  private func resolution(
    _ picks: [Axis: AxisValue],
    dry: [Axis: AxisValue],
    condition: Contamination?,
    inputs: Inputs = Inputs()
  ) -> RunwayResolution {
    let notGiven = picks.filter { given[$0.key] != $0.value }
    return RunwayResolution(
      choices: Choices(notGiven.mapValues { ChosenValues($0) }),
      inputs: inputs,
      picks: Choices(picks.mapValues { ChosenValues($0) }),
      condition: condition,
      dryChoices: Choices(dry.mapValues { ChosenValues($0) }),
      dryInputs: dryInputs
    )
  }

  // MARK: - Conditions

  private func resolution(ofCondition condition: Contamination) throws(Refusal)
    -> RunwayResolution
  {
    if isTurf { try refuseUncoveredGrass(condition) }
    let states = states(of: condition)
    let dry = try dryPicks()
    let picks = try picks(for: states, dry: dry)
    var inputs = Inputs()
    if let depth = depth(of: condition) { inputs.set(.depth, depth) }
    var resolution = resolution(picks, dry: dry, condition: condition, inputs: inputs)
    resolution.dryCoversCondition = isTurf && isCoveredByDry(states, describedBy: picks)
    return resolution
  }

  /// Whether the package has data for every length of the phase with a condition's values, and
  /// computes none from the one that describes it: those for the surface when dry are the condition's.
  private func isCoveredByDry(_ states: Set<RunwayState>, describedBy picks: [Axis: AxisValue])
    -> Bool
  {
    guard let axis = describingAxis(of: states, in: picks) else { return false }
    let described = Choices(picks.mapValues { ChosenValues($0) })
    let others = aircraft.equipment.merging(given).removing(RunwayVocabulary.axes)
    let choices = others.merging(described).evaluatorChoices
    return identities.allSatisfy { identity in
      dataflow.hasData(identity, choices)
        && !dataflow.isComputed(identity, from: axis.rawValue, choices)
    }
  }

  /// The axis whose value describes a condition.
  private func describingAxis(of states: Set<RunwayState>, in picks: [Axis: AxisValue]) -> Axis? {
    Self.conditionAxes.first { axis in picks[axis].map { covers($0, on: axis, states) } ?? false }
  }

  private func states(of condition: Contamination) -> Set<RunwayState> {
    switch condition {
      case .wetRunway: isTurf ? [.wetGrass] : [.wetPaved]
      case .waterOrSlush: [.standingWater, .slush]
      case .slushOrWetSnow: [.slush, .wetSnow]
      case .drySnow: [.drySnow]
      case .compactSnow: isTurf ? [.compactSnowUnpaved] : [.compactSnow]
      case .rwyCC: RunwayState.pavedContaminants.union([.wetPaved, .slippery])
    }
  }

  private func depth(of condition: Contamination) -> Measurement<UnitLength>? {
    switch condition {
      case .waterOrSlush(let depth), .slushOrWetSnow(let depth): depth
      case .drySnow, .compactSnow, .wetRunway, .rwyCC: nil
    }
  }

  /// On turf, only a wet runway has data, and only where a value covers wet grass.
  private func refuseUncoveredGrass(_ condition: Contamination) throws(Refusal) {
    guard condition == .wetRunway, describesWetGrass else { throw noData }
  }

  /// The contamination value that describes the condition, with its surface, else the surface value
  /// that does.
  private func picks(for states: Set<RunwayState>, dry: [Axis: AxisValue]) throws(Refusal)
    -> [Axis: AxisValue]
  {
    if let value = try pick(.runwayContamination, states) {
      return try picks(contaminatedBy: value, states, dry: dry)
    }
    guard let value = try passingOverDrySurface.pick(.runwaySurface, states) else { throw noData }
    return texture.merging([.runwaySurface: value]) { $1 }
  }

  /// A contamination value with the surface it lies on: the one it implies, which has to cover this
  /// runway's when dry or the condition as the value does, else this runway's when dry.
  private func picks(
    contaminatedBy value: AxisValue,
    _ states: Set<RunwayState>,
    dry: [Axis: AxisValue]
  ) throws(Refusal) -> [Axis: AxisValue] {
    let contamination = [Axis.runwayContamination: value]
    guard let implied = surface(impliedBy: value) else {
      return dry.merging(contamination) { $1 }
    }
    let covered = covered(by: implied, on: .runwaySurface)
    let described = self.covered(by: value, on: .runwayContamination).intersection(states)
    guard dryStates.isSubset(of: covered) || !isTurf && described.isSubset(of: covered) else {
      throw noData
    }
    return texture.merging(contamination) { $1 }.merging([.runwaySurface: implied]) { $1 }
  }

  private func surface(impliedBy value: AxisValue) -> AxisValue? {
    dataflow.axes[Axis.runwayContamination.rawValue]?.values
      .first { $0.name == value.rawValue }?
      .implies[Axis.runwaySurface.rawValue]
      .map(AxisValue.init(rawValue:))
  }

  // MARK: - Codes

  /// An aircraft that reads the code takes it on the dry runway's values. Any other takes a code
  /// below dry's as a contaminated runway: on turf a wet one, or one it has no value for, and on
  /// pavement one it asks for where it has data for any.
  private func resolution(ofCode code: UInt8) throws(Refusal) -> RunwayResolution {
    let condition = code == Self.dryCode ? nil : Contamination.rwyCC(code)
    if readsCode { return try dryResolution(on: condition, inputs: inputs(code: code)) }
    guard let condition else { return try dryResolution(on: nil) }
    return isTurf
      ? try resolution(ofCode: code, onTurf: condition) : try resolution(onPavement: condition)
  }

  /// A wet code is wet grass, where the aircraft has a value for that. A code below it isn't: the
  /// lengths for wet grass would understate it, so there is no data for it where the manual has them.
  private func resolution(ofCode code: UInt8, onTurf condition: Contamination) throws(Refusal)
    -> RunwayResolution
  {
    if code < Self.wetCode && isWetGrassInManual { throw noData }
    guard code >= Self.wetCode, describesWetGrass else { return try dryResolution(on: condition) }
    let wet = try resolution(ofCondition: .wetRunway)
    return wet.reported(as: condition, assuming: assumption(in: wet.picks))
  }

  private func resolution(onPavement condition: Contamination) throws(Refusal) -> RunwayResolution {
    let dry = try dryPicks()
    let states = states(of: condition)
    if let picks = try picks(givenFor: states, dry: dry) {
      return resolution(picks, dry: dry, condition: condition)
    }
    try askForCondition(states)
    return resolution(dry, dry: dry, condition: condition)
  }

  private func inputs(code: UInt8) -> Inputs {
    var inputs = Inputs()
    inputs.set(.rwycc, number: Double(code))
    return inputs
  }

  /// The values the caller gave for a condition, or nil where none given covers it.
  private func picks(givenFor states: Set<RunwayState>, dry: [Axis: AxisValue])
    throws(Refusal) -> [Axis: AxisValue]?
  {
    for axis in Self.conditionAxes {
      if let value = given[axis], covers(value, on: axis, states) {
        return try picks(taking: value, on: axis, states, dry: dry)
      }
    }
    return nil
  }

  private func picks(
    taking value: AxisValue,
    on axis: Axis,
    _ states: Set<RunwayState>,
    dry: [Axis: AxisValue]
  ) throws(Refusal) -> [Axis: AxisValue] {
    guard axis == .runwayContamination else {
      return texture.merging([.runwaySurface: value]) { $1 }
    }
    return try picks(contaminatedBy: value, states, dry: dry)
  }

  /// The value for wet grass among some picks, unless the caller chose it.
  private func assumption(in picks: Choices) -> AssumedRunwayValue? {
    let picks = picks.valuesByAxis.compactMapValues(\.only)
    guard let axis = describingAxis(of: [.wetGrass], in: picks), let value = picks[axis],
      given[axis] != value
    else { return nil }
    let axes = aircraft.package.variations(in: aircraft.configuration)
    let listed = axes.first { $0.axis == axis }?.values.first { $0.value == value }
    return AssumedRunwayValue(axis: axis, value: value, label: listed?.label ?? value.rawValue)
  }

  /// Asks for the condition on the first axis with data for it.
  private func askForCondition(_ states: Set<RunwayState>) throws(Refusal) {
    for axis in Self.conditionAxes {
      let values = valuesWithData(covering: states, on: axis)
      if !values.isEmpty { throw question(axis, values) }
    }
  }

  private func valuesWithData(covering states: Set<RunwayState>, on axis: Axis) -> [AxisValue] {
    covering(states, on: axis).filter { hasData($0, on: axis) }
  }

  // MARK: - Picking

  /// The values for this runway when dry. A value the caller chose for a condition of the surface is
  /// passed over.
  private func dryPicks() throws(Refusal) -> [Axis: AxisValue] {
    guard hasSurfaceAxis else {
      if isTurf { throw noData }
      return texture
    }
    var search = self
    if let chosen = given[.runwaySurface], !covers(chosen, on: .runwaySurface, dryStates) {
      search.given[.runwaySurface] = nil
    }
    guard let value = try search.pick(.runwaySurface, dryStates) else { throw noData }
    return texture.merging([.runwaySurface: value]) { $1 }
  }

  /// The value on an axis for some states: the narrowest covering them all, or nil where none covers
  /// any.
  ///
  /// Where several do, or only part of them is covered, the caller is asked if the aircraft has data
  /// for one. Otherwise the figure's own refusal says why there is none, so one refused as not held
  /// by the package is picked before the first declared.
  ///
  /// The caller's own value is taken where it covers them all, or where the caller would be asked. One
  /// that covers none is no match.
  private func pick(_ axis: Axis, _ states: Set<RunwayState>) throws(Refusal) -> AxisValue? {
    guard has(axis) else { return nil }
    let chosen = given.valuesByAxis[axis]
    let answer = chosen?.only.flatMap { covers($0, on: axis, states) ? $0 : nil }
    if chosen != nil && answer == nil { return nil }
    if let answer, coversAll(answer, on: axis, states) { return answer }
    let covering = covering(states, on: axis)
    let full = covering.filter { coversAll($0, on: axis, states) }
    let narrowest = full.map { covered(by: $0, on: axis).count }.min()
    let found =
      narrowest.map { count in full.filter { covered(by: $0, on: axis).count == count } }
      ?? covering
    if found.count == 1 && !full.isEmpty { return found[0] }
    if found.contains(where: { hasData($0, on: axis) }) {
      if full.isEmpty, let answer { return answer }
      throw question(axis, found)
    }
    return found.first { isUnextracted($0, on: axis) } ?? found.first
  }

  private func has(_ axis: Axis) -> Bool {
    dataflow.axes[axis.rawValue] != nil
  }

  /// The values the airframe may have on an axis that cover any of the states.
  private func covering(_ states: Set<RunwayState>, on axis: Axis) -> [AxisValue] {
    dataflow.possibleValues(of: axis.rawValue)
      .map(AxisValue.init(rawValue:))
      .filter { covers($0, on: axis, states) }
  }

  private func covers(_ value: AxisValue, on axis: Axis, _ states: Set<RunwayState>) -> Bool {
    !covered(by: value, on: axis).isDisjoint(with: states)
  }

  private func coversAll(_ value: AxisValue, on axis: Axis, _ states: Set<RunwayState>) -> Bool {
    states.isSubset(of: covered(by: value, on: axis))
  }

  private func covered(by value: AxisValue, on axis: Axis) -> Set<RunwayState> {
    guard let variation = dataflow.axes[axis.rawValue],
      let declared = variation.values.first(where: { $0.name == value.rawValue })
    else { return [] }
    let states =
      axis == .runwayContamination
      ? RunwayVocabulary.states(
        ofContamination: declared,
        in: variation,
        hasSurfaceAxis: hasSurfaceAxis
      )
      : RunwayVocabulary.states(ofSurface: declared.name)
    return states ?? []
  }

  /// The caller's choices with a value on a runway axis, and no other that is another runway's.
  private func assuming(_ value: AxisValue, on axis: Axis) -> [String: VariationChoice] {
    var choices = aircraft.equipment.merging(given).removing(RunwayVocabulary.axes)
    if let texture = texture[.runwayTexture] { choices[.runwayTexture] = texture }
    if axis == .runwayContamination, surface(impliedBy: value) == nil,
      let chosen = given[.runwaySurface], covers(chosen, on: .runwaySurface, dryStates)
    {
      choices[.runwaySurface] = chosen
    }
    choices[axis] = value
    return choices.evaluatorChoices
  }

  private func hasData(_ value: AxisValue, on axis: Axis) -> Bool {
    let choices = assuming(value, on: axis)
    return identities.contains { dataflow.hasData($0, choices) }
  }

  private func isUnextracted(_ value: AxisValue, on axis: Axis) -> Bool {
    guard let selection = dataflow.selection(of: assuming(value, on: axis)) else { return false }
    return identities.contains { identity in
      aircraft.package.refusals(
        of: identity,
        in: dataflow.configuration,
        selection: selection,
        requested: selection,
        reader: .lookup
      )
      .contains { $0.kind == .unextracted && $0.where.isEmpty }
    }
  }

  // MARK: - Refusals

  private func question(_ axis: Axis, _ values: [AxisValue]) -> Refusal {
    Refusal(
      .choiceRequired(axis: axis, values: values),
      "\(axis.rawValue) needs a choice from \(values.map(\.rawValue))"
    )
  }
}
