import Foundation

/// What the reports of an aircraft show, found from its declarations.
struct ReportIdentities {
  /// Every identity the aircraft gives.
  let identities: Set<Identity>
  let package: PerformancePackage
  let conditionLengths: ConditionLengths

  /// The identities that say whether a go-around meets its climb gradient.
  var goAroundAnswers: Set<Identity> {
    identities.filter { $0.phase == .goAround && package.yesOrNo.contains($0.rawValue) }
  }

  /// The one of them a landing report has, or nil where there are several to tell apart.
  var goAroundAnswer: Identity? { goAroundAnswers.count == 1 ? goAroundAnswers.first : nil }

  /// The speeds of some phases that no field of their own shows.
  func speeds(of phases: Set<Phase>) -> Set<Identity> {
    let shown = [ReportField.Vref, .approachSpeed].compactMap(\.identity)
    return identities.filter { identity in
      identity.phase.map(phases.contains) == true
        && identity.quantity?.hasPrefix("speed-") == true && !shown.contains(identity)
    }
  }

  func limitWeights(of phase: Phase) -> Set<Identity> {
    identities.filter { identity in
      guard identity.phase == phase, let quantity = identity.quantity,
        quantity == "maximum-weight" || quantity.hasSuffix("limit-weight")
      else { return false }
      return package.identityUnit(identity.rawValue).map(PackageUnit.init(rawValue:))?.dimension
        is UnitMass
    }
  }

  /// Everything a report of a phase may show, with the figures of the phases it covers beside it.
  func shown(for phase: Phase, with phases: Set<Phase>) -> Set<Identity> {
    let fields = ReportField.allCases.compactMap(\.identity)
      .filter { $0.phase.map(phases.contains) == true }
    let lengths = phase.principalIdentities.flatMap { conditionLengths.candidates[$0] ?? [] }
    return identities.intersection(fields + lengths)
      .union(speeds(of: phases))
      .union(limitWeights(of: phase))
  }
}

extension PerformanceCalculator {
  /// Every identity of the aircraft that ``takeoff(_:)`` may show a figure of: its lengths, those a
  /// runway condition has under names of their own, its climb, speeds and limit weights.
  ///
  /// Give them to ``Aircraft/options(for:given:)-(Set<Identity>,_)`` to offer every choice that
  /// something in the report depends on.
  public var takeoffIdentities: Set<Identity> {
    reportIdentities.shown(for: .takeoff, with: [.takeoff])
  }

  /// Every identity of the aircraft that ``landing(_:)`` may show a figure of, as
  /// ``takeoffIdentities`` has a takeoff's, with those of the go-around.
  public var landingIdentities: Set<Identity> {
    reportIdentities.shown(for: .landing, with: [.landing, .goAround])
      .union(reportIdentities.goAroundAnswer.map { [$0] } ?? [])
  }

  var reportIdentities: ReportIdentities {
    ReportIdentities(
      identities: aircraft.identities,
      package: aircraft.package,
      conditionLengths: conditionLengths
    )
  }
}
