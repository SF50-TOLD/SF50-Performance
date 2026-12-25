/// A figure whose operating limits are judged at other inputs than it is read with.
extension Calculation {
  /// Computes an identity with these inputs, its operating limits judged at those of `actual`, such
  /// as a length read in still air whose wind limits hold for the wind there is.
  func evaluate(_ identity: Identity, judgingLimitsAt actual: Calculation) -> Figure {
    let computation = onRunway.computed(identity, from: nil)
    var figure = accounting(for: computation, from: nil)
    guard let value = figure.number, let choices = figure.choices?.choices else { return figure }
    var bounded = computation.trace.identitiesBounded.union([identity.rawValue])
    if let runway {
      let dry = dryComputation(beside: computation.figure, runway, from: nil)
      bounded.formUnion(dry.trace.identitiesBounded)
    }
    for var end in actual.onRunway.assuming(figure.assumedDepth).ends(choices, from: nil) {
      end.limitPolicy = limits
      let exceeded = try? end.exceedances(of: bounded, [identity.rawValue: value])
      figure.exceeded = exceeded ?? figure.exceeded
    }
    return judgingCodeOnGrass(figure)
  }
}

// MARK: - A condition code on grass

extension Calculation {
  /// A figure on grass whose condition code nothing tells the aircraft, with the limits that allow no
  /// runway the code can mean as exceeded rather than undetermined.
  func judgingCodeOnGrass(_ figure: Figure) -> Figure {
    guard let runway, runway.leavesCodeOnGrassOut else { return figure }
    var judged = figure
    judged.exceeded = figure.exceeded.map { prohibition($0, on: figure) ?? $0 }
    return judged
  }

  /// A limit that depends on what lies on the runway as exceeded, where it holds for a figure's
  /// choices and allows nothing the code can mean on grass.
  private func prohibition(_ limit: LimitExceedance, on figure: Figure) -> LimitExceedance? {
    guard limit.isOpenOnRunway, let selection = figure.choices?.selection else { return nil }
    let configuration = aircraft.configuration.rawValue
    let axes = aircraft.package.declaredVariations(in: configuration)
    let axis = Axis(rawValue: limit.variable)
    let allowances = (aircraft.package.limits[configuration] ?? [])
      .filter { $0.isOf(limit) && $0.holds(for: selection) }
      .compactMap(\.allowedValues)
    let prohibiting = allowances.first { allowed in
      !allowed.contains { RunwayVocabulary.coversGrassBelowWet($0, on: axis, among: axes) }
    }
    return prohibiting.map { allowed in
      let meanings = (axes[limit.variable]?.valueNames ?? []).filter {
        RunwayVocabulary.isBelowWet($0, on: axis, among: axes)
      }
      return limit.exceeded(by: .selection(chosen: meanings.sorted(), allowed: allowed))
    }
  }
}

extension PackageLimit {
  /// The values it allows of the axis it bounds; nil for a limit on a number.
  fileprivate var allowedValues: [String]? {
    if case .values(let allowed) = value { allowed } else { nil }
  }

  /// Whether an exceedance is of this limit.
  fileprivate func isOf(_ exceedance: LimitExceedance) -> Bool {
    name == exceedance.name && bounds == exceedance.variable && sources == exceedance.sources
      && requires.sorted() == exceedance.requires && excludes.sorted() == exceedance.excludes
  }

  /// Whether its conditions are met by a selection, and none of its tests is of what lies on the
  /// runway.
  fileprivate func holds(for selection: Choices) -> Bool {
    conditions.allSatisfy { axis, value in
      selection[all: Axis(rawValue: axis)].contains(AxisValue(rawValue: value))
    } && !`where`.contains(where: \.isOfRunway)
  }
}

extension Test {
  fileprivate var isOfRunway: Bool {
    !RunwayVocabulary.inputs.isDisjoint(with: variables.map(Variable.init(rawValue:)))
      || !RunwayVocabulary.axes.isDisjoint(with: selectedAxes.map(Axis.init(rawValue:)))
  }
}

extension LimitExceedance {
  /// The same limit, exceeded in another way.
  fileprivate func exceeded(by excess: Excess) -> Self {
    Self(
      name: name,
      variable: variable,
      excess: excess,
      requires: requires,
      excludes: excludes,
      sources: sources
    )
  }
}
