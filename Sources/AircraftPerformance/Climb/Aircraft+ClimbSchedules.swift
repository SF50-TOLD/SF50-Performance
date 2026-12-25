extension Aircraft {
  /// The axes whose values tell one climb schedule from another.
  private static let scheduleAxes: [Axis] = [
    .climbSchedule, .climbTechnique, .antiIce, .airframeIce
  ]

  /// The climb schedules the aircraft has rate or gradient data for, its default first.
  ///
  /// The schedules differ on the climb schedule, the climb technique, anti-ice and airframe ice,
  /// where the climb rate, gradient or speed depends on them. A schedule may be one that a limit
  /// prohibits, whose figures say so.
  ///
  /// - Parameter choices: Values already chosen. A schedule keeps those on the axes above.
  /// - Throws: A ``Refusal`` of kind ``Refusal/Kind/choiceRequired(axis:values:)`` where the climb
  ///   figures wait for a choice on another axis, and as ``choices(for:given:)-(Set<Identity>,_)``
  ///   refuses the given values.
  public func climbSchedules(given choices: Choices = [:]) throws(Refusal) -> [ClimbSchedule] {
    // Refuses given values that don't resolve, which no schedule would otherwise say.
    _ = try self.choices(for: [], given: choices)
    var schedules = [ClimbSchedule]()
    for combination in scheduleCombinations(given: choices) {
      let chosen = choices.merging(combination)
      guard hasClimbData(under: chosen), try settles(chosen) else { continue }
      schedules.append(ClimbSchedule(choices: combination))
    }
    return defaultFirst(schedules, given: choices)
  }

  /// The phase's rate, gradient and speed that the configuration gives.
  func climbIdentities(of phase: Phase) -> Set<Identity> {
    identities.intersection(
      ["climb-rate", "climb-gradient", "speed-climb"].map { Identity(phase, $0) }
    )
  }

  /// Every combination of values on the schedule axes the climb figures name, in declared order,
  /// an axis with a given value having that one only.
  private func scheduleCombinations(given: Choices) -> [Choices] {
    let dataflow = dataflow()
    let explicit = equipment.merging(given).evaluatorChoices
    let named = climbIdentities(of: .climb).reduce(into: Set<String>()) {
      $0.formUnion(dataflow.axes(metBy: $1.rawValue, explicit))
    }
    return Self.scheduleAxes.filter { named.contains($0.rawValue) }
      .reduce(into: [Choices()]) { combinations, axis in
        let values =
          given.valuesByAxis[axis].map { [$0] }
          ?? dataflow.possibleValues(of: axis.rawValue).map {
            ChosenValues(AxisValue(rawValue: $0))
          }
        combinations = combinations.flatMap { combination in
          values.map { combination.merging(Choices([axis: $0])) }
        }
      }
  }

  private func hasClimbData(under choices: Choices) -> Bool {
    let dataflow = dataflow()
    let explicit = equipment.merging(choices).evaluatorChoices
    return [Identity.climbClimbRate, .climbClimbGradient].contains {
      dataflow.hasData($0.rawValue, explicit)
    }
  }

  /// Whether a schedule's values resolve.
  ///
  /// - Throws: The question, where the figures wait for a choice.
  private func settles(_ choices: Choices) throws(Refusal) -> Bool {
    do {
      _ = try self.choices(for: climbIdentities(of: .climb), given: choices)
      return true
    } catch {
      if case .choiceRequired = error.kind { throw error }
      return false
    }
  }

  /// The schedules with the one the airplane flies when nothing is chosen first.
  private func defaultFirst(_ schedules: [ClimbSchedule], given: Choices) -> [ClimbSchedule] {
    guard let settled = try? choices(for: climbIdentities(of: .climb), given: given) else {
      return schedules
    }
    let isDefault = { (schedule: ClimbSchedule) in
      schedule.choices.valuesByAxis.allSatisfy { axis, values in
        settled.selection.valuesByAxis[axis] == values
      }
    }
    return schedules.filter(isDefault) + schedules.filter { !isDefault($0) }
  }
}
