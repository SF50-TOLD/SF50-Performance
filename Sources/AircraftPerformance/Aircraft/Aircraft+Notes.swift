extension Aircraft {
  /// The configuration's notes that always apply, in the package's order.
  public var disclaimers: [ConfigurationNote] {
    configurationNotes.filter(\.isUnconditional)
  }

  private var configurationNotes: [ConfigurationNote] {
    package.configurationNotes[configuration.rawValue] ?? []
  }

  /// The configuration's conditional notes whose every condition the values meet, in the package's
  /// order. ``disclaimers`` aren't among them.
  public func notes(matching choices: ResolvedChoices) -> [ConfigurationNote] {
    configurationNotes.filter {
      !$0.isUnconditional && $0.applies(to: choices.selection)
    }
  }

  /// The notes of effects the manual states that a figure leaves out, in the package's order.
  func notesUnapplied(in figure: Figure) -> [ConfigurationNote] {
    guard figure.refusal == nil, let selection = figure.choices?.selection else { return [] }
    return configurationNotes.filter {
      $0.isUnapplied && $0.concerns(figure.identity) && $0.applies(to: selection)
    }
  }
}
