extension Dataflow {
  /// What a calculation's inputs say of the numeric tests a walk meets.
  struct GivenInputs {
    /// The calculation, and for a segment the one at its start.
    let calculations: [Evaluation]

    /// The variables read at other values than the inputs', as below a solution or within a band.
    var varied: Set<String> = []

    /// Whether a test may hold, and whether it may not: both where the inputs don't tell.
    func outcomes(of variable: String, _ comparison: Test.Comparison, _ value: Double)
      -> Set<Bool>
    {
      calculations.reduce(into: []) { outcomes, calculation in
        guard isGiven(variable, by: calculation),
          let given = try? calculation.variable(variable, pins: [:])
        else {
          outcomes = [true, false]
          return
        }
        outcomes.insert(comparison.holds(given, value))
      }
    }

    func varying(_ variables: Set<String>) -> Self {
      Self(calculations: calculations, varied: varied.union(variables))
    }

    /// Whether a calculation has a variable's value from its inputs alone.
    private func isGiven(
      _ variable: String,
      by calculation: Evaluation,
      visiting: Set<String> = []
    ) -> Bool {
      let package = calculation.package
      guard !varied.contains(variable), !visiting.contains(variable),
        !package.identityNames.contains(variable)
      else { return false }
      if calculation.inputs[variable] != nil { return true }
      guard let derivation = package.variables[variable]?.derivation else { return false }
      return derivation.sources.allSatisfy {
        isGiven($0, by: calculation, visiting: visiting.union([variable]))
      }
    }
  }
}
