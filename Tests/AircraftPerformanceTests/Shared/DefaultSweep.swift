@testable import AircraftPerformance

/// The default rule on one phase of an airplane, answering every question it asks with each value it
/// offers.
struct DefaultSweep {
  /// More questions than any one phase has axes to ask about.
  private static let mostQuestions = 8

  let airplane: Aircraft
  let phase: Phase

  /// Where an answer path neither settles nor asks, or settles on a default that a limit on a
  /// selection excludes.
  func failures(given: Choices = [:], questions: Int = 0) -> [String] {
    do throws(Refusal) {
      return excludedDefaults(try airplane.choices(for: phase, given: given), given: given)
    } catch {
      guard case let .choiceRequired(axis, values) = error.kind, !values.isEmpty,
        given.valuesByAxis[axis] == nil, questions < Self.mostQuestions
      else { return ["\(describe(given)): \(error)"] }
      return values.flatMap { value in
        var answered = given
        answered[axis] = value
        return failures(given: answered, questions: questions + 1)
      }
    }
  }

  private func excludedDefaults(_ resolved: ResolvedChoices, given: Choices) -> [String] {
    let principal = airplane.principalIdentities(of: phase)
    return airplane.limitations.applicable(choices: resolved.choices).compactMap { limit in
      guard case .axis(let axis) = limit.bound, case .values(let allowed) = limit.value,
        !limit.identities.isDisjoint(with: principal),
        !resolved.selection[all: axis].isSubset(of: allowed),
        [.baseline, .onlyValueWithData].contains(resolved.origins[axis])
      else { return nil }
      return "\(describe(given)): \(limit.name) excludes the default on \(axis)"
    }
  }

  private func describe(_ given: Choices) -> String {
    "\(airplane.configuration) \(phase.rawValue) \(given.evaluatorChoices)"
  }
}
