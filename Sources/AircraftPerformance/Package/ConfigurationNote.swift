/// Guidance a manual gives about a configuration, such as why a figure applies unchanged.
public struct ConfigurationNote: Sendable, Hashable {
  /// What the note is about.
  public let subject: String

  /// The note's wording, or nil where the package is published without it.
  public let text: String?

  /// Where the manual prints it.
  public let sources: [String]

  /// The values on the package's axes it applies under, all of which must be chosen; empty when it
  /// always applies.
  public let conditions: Choices

  /// Whether the manual states an effect on some figures that they leave out. A report says so
  /// beside each of them.
  public let isUnapplied: Bool

  /// Globs over the identities it is about; empty when it isn't about particular ones.
  let identities: [String]

  var isUnconditional: Bool { conditions.valuesByAxis.isEmpty }

  func applies(to selection: Choices) -> Bool {
    conditions.valuesByAxis.allSatisfy { axis, chosen in
      chosen.values.isSubset(of: selection[all: axis])
    }
  }

  func concerns(_ identity: Identity) -> Bool {
    identities.contains { identity.rawValue.matches(glob: $0) }
  }
}

extension ConfigurationNote {
  init(_ entry: Manifest.Note) {
    self.init(
      subject: entry.subject,
      text: entry.text,
      sources: entry.sources,
      conditions: Choices(entry.conditions),
      isUnapplied: entry.unapplied ?? false,
      identities: entry.identities ?? []
    )
  }
}
