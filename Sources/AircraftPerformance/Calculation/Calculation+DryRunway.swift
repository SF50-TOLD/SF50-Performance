/// The figure a runway condition's is compared with, for the same airplane on the same surface when
/// dry.
extension Calculation {
  /// An identity on the dry runway with the values a figure on the condition was settled with or,
  /// where the package gives none with those, with the values the dry runway settles itself.
  ///
  /// The caller's values that imply the condition, and those on an axis the dry runway's own values
  /// imply another value on, are left out of both.
  func dryComputation(
    beside figure: Figure,
    _ runway: RunwayResolution,
    from start: Inputs?
  ) -> Computation {
    let unfit = axesImplyingCondition(runway, in: figure)
      .union(axesContradictingDryRunway(runway, in: figure))
    var dry = onDryRunway(runway)
    dry.choices = dry.choices.removing(unfit)
    guard let settled = figure.choices else { return dry.computed(figure.identity, from: start) }
    var alike = dry
    alike.choices = settled.selection
      .removing(unfit.union(RunwayVocabulary.axes).union(settled.impliedAxes))
      .merging(dry.choices)
    let computation = alike.computed(figure.identity, from: start)
    guard computation.figure.number != nil else {
      return dry.computed(figure.identity, from: start)
    }
    let added = Set(alike.choices.valuesByAxis.keys).subtracting(dry.choices.valuesByAxis.keys)
    return Computation(
      figure: computation.figure.attributing(added, as: settled),
      trace: computation.trace
    )
  }

  /// The axes beside the runway's with a value, in a figure or the caller's, that implies another
  /// runway than the dry one.
  func axesImplyingCondition(_ runway: RunwayResolution, in figure: Figure) -> Set<Axis> {
    Set(
      choicesBesideRunway(in: figure)
        .filter { axis, values in
          implications(of: values, on: axis).contains { isOfCondition($0, runway) }
        }
        .map(\.key)
    )
  }

  /// The axes beside the runway's with a value, in a figure or the caller's, other than the one a
  /// value of the dry runway implies there.
  private func axesContradictingDryRunway(_ runway: RunwayResolution, in figure: Figure)
    -> Set<Axis>
  {
    let chosen = choicesBesideRunway(in: figure)
    let implied = RunwayVocabulary.axes.flatMap { axis in
      dryValue(on: axis, runway).map { implications(of: ChosenValues($0), on: axis) } ?? []
    }
    return Set(
      implied.compactMap { pair in
        let axis = Axis(rawValue: pair.axis)
        let value = ChosenValues(AxisValue(rawValue: pair.value))
        return chosen.contains { $0.key == axis && $0.value != value } ? axis : nil
      }
    )
  }

  /// The caller's values and those the figure was computed with, which differ on an axis where a
  /// dry figure stands in for the condition's.
  private func choicesBesideRunway(in figure: Figure) -> [(key: Axis, value: ChosenValues)] {
    [choices, figure.choices?.selection ?? [:]].flatMap {
      $0.removing(RunwayVocabulary.axes).valuesByAxis.map { ($0.key, $0.value) }
    }
  }

  private func isOfCondition(_ implied: AxisPair, _ runway: RunwayResolution) -> Bool {
    let axis = Axis(rawValue: implied.axis)
    return RunwayVocabulary.axes.contains(axis)
      && implied.value != dryValue(on: axis, runway)?.rawValue
  }

  /// The value of a runway axis when dry: the resolution's, else the axis's baseline.
  private func dryValue(on axis: Axis, _ runway: RunwayResolution) -> AxisValue? {
    let variations = aircraft.package.declaredVariations(in: aircraft.configuration.rawValue)
    return runway.dryChoices[axis]
      ?? variations[axis.rawValue]?.baseline.map(AxisValue.init(rawValue:))
  }

  /// The values a dry figure was computed with that the condition's figure wasn't, those of the
  /// runway and those that imply the condition aside.
  func choicesMade(by dry: Figure, unlike figure: Figure) -> Choices {
    guard let runway, let made = dry.choices else { return [:] }
    let implying = axesImplyingCondition(runway, in: figure)
    return Choices(
      made.selection.removing(implying.union(RunwayVocabulary.axes)).valuesByAxis
        .filter { axis, values in
          !made.impliedAxes.contains(axis)
            && figure.choices?.selection.valuesByAxis[axis] != values
        }
    )
  }
}

extension Figure {
  /// This figure with another settlement's origins for the values it took from there, none of which
  /// the caller chose.
  fileprivate func attributing(_ axes: Set<Axis>, as settled: ResolvedChoices) -> Self {
    var figure = self
    figure.choices = choices?.attributing(axes, as: settled)
    figure.unreadChoices = unreadChoices.removing(axes)
    return figure
  }
}

extension ResolvedChoices {
  fileprivate var impliedAxes: Set<Axis> { Set(origins.filter { $1 == .implied }.keys) }

  fileprivate func attributing(_ axes: Set<Axis>, as other: Self) -> Self {
    let origins = origins.merging(other.origins.filter { axes.contains($0.key) }) { $1 }
    let baselines = Set(axes.filter { origins[$0] == .baseline })
    return Self(selection: selection, choices: choices.removing(baselines), origins: origins)
  }
}
