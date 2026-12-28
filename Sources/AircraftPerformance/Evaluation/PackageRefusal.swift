#if canImport(Darwin)
  private import Darwin
#elseif canImport(Glibc)
  private import Glibc
#endif

/// Identities a package gives no figure for under some variation values.
struct PackageRefusal: Sendable, ReaderBound {
  let kind: Manifest.Refusal.Kind

  /// Axis to value; a nil value matches an axis the selection leaves unset.
  let conditions: [String: String?]

  /// Globs over the identities it refuses; empty for every identity.
  let identities: [String]

  /// Globs over the identities it leaves.
  let exceptions: [String]

  /// Tests that must all hold for it to apply.
  let `where`: [Test]

  /// Axes that must each hold more than one value for it to apply.
  let several: [String]

  let reader: TableReader?
  let reason: String
  let sources: [String]

  /// The axes it applies to only while the selection leaves them unset.
  var unsetAxes: [String] {
    conditions.filter { $0.value == nil }.keys.sorted()
  }

  init(_ entry: Manifest.Refusal) throws(Refusal) {
    kind = entry.kind
    conditions = entry.conditions
    identities = entry.identities
    exceptions = entry.except ?? []
    self.where = try Test.list(entry.where)
    several = entry.several ?? []
    reader = try entry.reader.map(TableReader.decoding)
    reason = entry.reason
    sources = entry.sources
  }

  /// Whether it refuses an identity under a selection wherever its tests hold.
  func concerns(_ identity: String, selection: ResolvedSelection) -> Bool {
    conditions.allSatisfy { axis, value in
      value.map { selection.holds($0, on: axis) } ?? (selection[axis] == nil)
    } && several.allSatisfy { (selection[$0]?.count ?? 0) > 1 } && covers(identity)
  }

  /// Why it refuses an identity, naming the values, the reason and its sources.
  func refusal(of identity: String) -> Refusal {
    let values = conditions.sorted { $0.key < $1.key }
      .map { "\($0.key)=\($0.value ?? "unset")" }
      .joined(separator: ", ")
    let cited = sources.isEmpty ? "" : " (\(sources.joined(separator: "; ")))"
    let (refusalKind, why): (Refusal.Kind, String) =
      switch kind {
        case .unsupported: (.unsupportedSelection, "is unsupported")
        case .unextracted: (.unextractedSelection, "is not in the package")
        case .ineffective: (.ineffectiveSelection, "is on no airframe of the configuration")
        case .unselected: (.unselected(axes: unsetAxes), "needs a choice")
      }
    return Refusal(
      refusalKind,
      "\(identity)\(values.isEmpty ? "" : " with ")\(values) \(why): \(reason)\(cited)"
    )
  }

  /// Whether its identities include one, whatever the selection.
  func covers(_ identity: String) -> Bool {
    (identities.isEmpty || identities.contains { identity.matches(glob: $0) })
      && !exceptions.contains { identity.matches(glob: $0) }
  }
}

extension String {
  /// Whether an identity is one that a package's glob names.
  func matches(glob: String) -> Bool { unsafe fnmatch(glob, self, 0) == 0 }
}
