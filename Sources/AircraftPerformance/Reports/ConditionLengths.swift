import Foundation

/// The lengths a package gives under names of its own that may stand for a principal length on a
/// wet or contaminated runway, found from its declarations.
///
/// Such a length is computed from the principal one and from no other principal length that isn't
/// computed from that one itself. A difference of lengths, such as the part of a distance that is
/// flown, is no length to compare with a runway's. An accelerate-stop or accelerate-go distance is
/// a field of its own.
struct ConditionLengths: Sendable {
  private static let principal: Set<Identity> = Set(
    Phase.takeoff.principalIdentities + Phase.landing.principalIdentities
  )
  private static let separate: Set<Identity> = [
    .takeoffAccelerateStopDistance, .takeoffAccelerateGoDistance
  ]

  /// Each principal length's candidates, sorted.
  let candidates: [Identity: [Identity]]

  /// The lengths computed from the runway condition code, on some runway at least.
  let readingCode: Set<Identity>

  /// The phases with such a length.
  let phasesReadingCode: Set<Phase>

  init(_ aircraft: Aircraft) {
    // Either reader's rules together may compute two principal lengths from each other.
    let dataflow = aircraft.dataflow(for: .lookup)
    var found = [Identity: [Identity]]()
    for identity in aircraft.identities.sorted() where Self.mayStandIn(identity, aircraft, dataflow)
    {
      guard let length = Self.length(reachedBy: identity, dataflow) else { continue }
      if identity.phase == nil || identity.phase == length.phase {
        found[length, default: []].append(identity)
      }
    }
    candidates = found
    let reading = aircraft.identities.filter {
      Self.isLength($0, aircraft) && dataflow.isReachingCode(from: $0)
    }
    readingCode = reading
    phasesReadingCode = Set(
      reading.compactMap(\.phase)
        + found.filter { !reading.isDisjoint(with: $0.value) }.compactMap(\.key.phase)
    )
  }

  private static func mayStandIn(
    _ identity: Identity,
    _ aircraft: Aircraft,
    _ dataflow: Dataflow
  ) -> Bool {
    let combinations = aircraft.package.combinations(producing: identity.rawValue)
    guard !principal.contains(identity), !separate.contains(identity),
      !combinations.contains(where: { $0.rule == .difference }),
      !isIntermediate(identity, combinations, dataflow)
    else { return false }
    return isLength(identity, aircraft)
  }

  /// Whether a length is only one that others are computed from: another length as it is under other
  /// choices, with no correction of its own and a name that belongs to no phase.
  private static func isIntermediate(
    _ identity: Identity,
    _ combinations: [Combination],
    _ dataflow: Dataflow
  ) -> Bool {
    identity.phase == nil && !combinations.isEmpty && combinations.allSatisfy(\.isRestatement)
      && dataflow.corrections[identity.rawValue] == nil
  }

  private static func isLength(_ identity: Identity, _ aircraft: Aircraft) -> Bool {
    aircraft.package.identityUnit(identity.rawValue)
      .map { PackageUnit(rawValue: $0).dimension is UnitLength } ?? false
  }

  /// The one principal length an identity is computed from that no other it is computed from is
  /// computed from in turn.
  private static func length(reachedBy identity: Identity, _ dataflow: Dataflow) -> Identity? {
    let reached = dataflow.identities(reachedBy: identity.rawValue)
      .map(Identity.init(rawValue:))
      .filter(principal.contains)
    let outermost = reached.filter { length in
      !reached.contains { other in
        other != length
          && dataflow.identities(reachedBy: other.rawValue).contains(length.rawValue)
      }
    }
    return outermost.count == 1 ? outermost.first : nil
  }
}

extension Dataflow {
  /// Every identity an identity is computed from, however deeply, under any choices.
  func identities(reachedBy root: String) -> Set<String> {
    var reached = Set<String>()
    var pending = [root]
    while let identity = pending.popLast() {
      for read in reads(of: identity)
      where identities.contains(read.name) && reached.insert(read.name).inserted {
        pending.append(read.name)
      }
    }
    return reached
  }

  /// Whether an identity is computed from the runway condition code under any choices.
  fileprivate func isReachingCode(from identity: Identity) -> Bool {
    identities(reachedBy: identity.rawValue).union([identity.rawValue]).contains {
      reads(of: $0).contains { $0.name == Variable.rwycc.rawValue }
    }
  }

  private func reads(of identity: String) -> [Declaration.Read] {
    let declarations =
      (producers[identity] ?? []) + (corrections[identity] ?? [])
      + (interpolations[identity] ?? [])
    return declarations.flatMap(\.reads)
  }
}
