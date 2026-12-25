public import Foundation

/// A user input identities are computed from.
public struct InputRequirement: Sendable, Hashable {
  /// The input.
  public let variable: Variable

  /// The unit the package takes it in.
  public let unit: PackageUnit

  /// False when only a limit that applies "if given", or a refusal of data beyond it, reads it:
  /// supplying it adds a check, never a figure. False too for the depth on a runway wet or under dry
  /// snow where each figure has an ``onlyValue`` for it, which is assumed unless another is given.
  public let isRequired: Bool

  /// Sets of variables that supply this one when given together, by the package's derivations.
  public let alternatives: [Set<Variable>]

  /// The one value every correction that reads it is published for, where that is all that reads it.
  public let onlyValue: Measurement<Dimension>?

  /// Whether the variables given include this one, or all of one of its ``alternatives``.
  public func isSatisfied(by given: Set<Variable>) -> Bool {
    given.contains(variable) || alternatives.contains { $0.isSubset(of: given) }
  }
}

extension Aircraft {
  /// The user inputs that identities are computed from under the choices, sorted by variable.
  ///
  /// The choices are completed by the default rule; where it has to ask, only what is given counts.
  ///
  /// - Throws: A ``Refusal`` of kind ``Refusal/Kind/ineffectiveSelection`` for a configuration the
  ///   airframe may not fly, or a value it can't have, as ``choices(for:given:)-(Set<Identity>,_)``
  ///   refuses it.
  public func requiredInputs(for identities: Set<Identity>, choices: Choices = [:])
    throws(Refusal) -> [InputRequirement]
  {
    let dataflow = dataflow()
    let resolved = try settledChoices(for: identities, given: choices, dataflow: dataflow)
    let settled = resolved?.choices ?? equipment.merging(choices)
    var found = [String: Usage]()
    for identity in identities.sorted() {
      let usages = dataflow.inputs(of: identity.rawValue, settled.evaluatorChoices)
      for (name, var usage) in usages {
        if assumedValue(of: name, usage, dataflow, settled) != nil { usage.isRequired = false }
        found[name, default: Usage()].formUnion(usage)
      }
    }
    return found.sorted { $0.key < $1.key }.map { name, usage in
      requirement(name, usage)
    }
  }

  /// The contaminant's depth an identity's figure is computed for where the caller gives none, nil
  /// where it has to be asked for or nothing reads it.
  func assumedDepth(for identity: Identity, _ choices: Choices) -> Measurement<Dimension>? {
    let name = Variable.depth.rawValue
    guard package.variables[name] != nil else { return nil }
    let dataflow = dataflow()
    return dataflow.inputs(of: identity.rawValue, choices.evaluatorChoices)[name].flatMap {
      assumedValue(of: name, $0, dataflow, choices)
    }
  }

  /// The value to take for an input the caller doesn't give, nil for one that has to be asked for.
  ///
  /// Only a contaminant's depth is assumed, on a runway reported without one, where every correction
  /// an identity reads it for is published for that depth alone.
  private func assumedValue(
    of name: String,
    _ usage: Usage,
    _ dataflow: Dataflow,
    _ choices: Choices
  ) -> Measurement<Dimension>? {
    guard name == Variable.depth.rawValue,
      let selection = dataflow.selection(of: choices.evaluatorChoices),
      RunwayVocabulary.isToldWithoutDepth(selection, on: dataflow.axes)
    else { return nil }
    return onlyValue(of: name, usage)
  }

  private func requirement(_ name: String, _ usage: Usage) -> InputRequirement {
    InputRequirement(
      variable: Variable(rawValue: name),
      unit: unit(of: name),
      isRequired: usage.isRequired,
      alternatives: package.alternatives(to: name)
        .map { Set($0.map(Variable.init(rawValue:))) },
      onlyValue: onlyValue(of: name, usage)
    )
  }

  private func onlyValue(of name: String, _ usage: Usage) -> Measurement<Dimension>? {
    guard usage.values.count == 1, case let value?? = usage.values.first,
      let dimension = package.dimension(of: name, in: unit(of: name))
    else { return nil }
    return Measurement(value: value, unit: dimension)
  }

  private func unit(of name: String) -> PackageUnit {
    PackageUnit(rawValue: package.variables[name]?.units.first ?? Vocabulary.dimensionless)
  }
}

extension PerformancePackage {
  /// The sets of variables a variable can be derived from, however deeply, in a stable order.
  func alternatives(to name: String, visiting: Set<String> = []) -> [Set<String>] {
    guard let derivation = variables[name]?.derivation, !visiting.contains(name) else { return [] }
    let visiting = visiting.union([name])
    let found = derivation.sources.reduce(into: [Set<String>()]) { sets, source in
      let ways = [[source]] + alternatives(to: source, visiting: visiting)
      sets = sets.flatMap { set in ways.map { set.union($0) } }
    }
    return Set(found.filter { $0.isDisjoint(with: visiting) })
      .sorted { $0.sorted().lexicographicallyPrecedes($1.sorted()) }
  }
}
