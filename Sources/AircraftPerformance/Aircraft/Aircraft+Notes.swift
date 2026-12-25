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
}
