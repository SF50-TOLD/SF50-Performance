import RealModule

extension Calculation {
  /// How many times a shift that leaves no figure in either direction is halved.
  private static let mostHalvings = 4

  /// A figure's uncertainty from that of each equation read for it, as one standard deviation in the
  /// figure's unit: the root of the sum of the squares of what each equation alone moves the figure
  /// by.
  ///
  /// An equation read at several points is shifted at all of them together, except that the two ends
  /// of a segment are taken apart: an equation's errors at two altitudes are close to independent, so
  /// the segment's difference doesn't cancel them.
  ///
  /// It is zero for a figure that read no equation, and nil for one with no value, where no shift
  /// tells what an equation moves it by, or without ``findsUncertainty``.
  ///
  /// - Parameters:
  ///   - figure: A figure this calculation gave.
  ///   - start: The inputs at the segment's start, for a figure of ``segment(_:from:)``.
  func uncertainty(of figure: Figure, from start: Inputs? = nil) -> Double? {
    guard findsUncertainty, let value = figure.value else { return nil }
    var total = 0.0
    for shift in figure.equationShifts {
      let change = changePerDeviation(from: value) { deviations in
        var shift = shift
        shift.deviations = deviations
        return self.value(of: figure.identity, from: start, shiftedBy: shift)
      }
      guard let change else { return nil }
      total = .hypot(total, change)
    }
    return total
  }

  /// How far a figure moves for a shift of one standard deviation, found from the largest shift that
  /// leaves a figure in either direction: a whole deviation, or one halved until it does.
  ///
  /// - Parameters:
  ///   - value: The figure without a shift.
  ///   - moved: Gives the figure shifted by a number of deviations, or nil where there is none.
  private func changePerDeviation(from value: Double, _ moved: (Double) -> Double?) -> Double? {
    var deviations = 1.0
    for _ in 0...Self.mostHalvings {
      if let change = change(from: value, to: moved(deviations), or: moved(-deviations)) {
        return change / deviations
      }
      deviations /= 2
    }
    return nil
  }

  /// Half the distance between a figure shifted up and shifted down, or where there is only one of
  /// them, its distance from the figure.
  private func change(from value: Double, to up: Double?, or down: Double?) -> Double? {
    switch (up, down) {
      case let (up?, down?): abs(up - down) / 2
      case (let only?, nil), (nil, let only?): abs(only - value)
      case (nil, nil): nil
    }
  }

  /// An identity's value by equation with one of them shifted, or nil where there is none.
  private func value(
    of identity: Identity,
    from start: Inputs?,
    shiftedBy shift: EquationShift
  ) -> Double? {
    var shifted = self
    shifted.shift = shift
    let figure = start.map { shifted.segment(identity, from: $0) } ?? shifted.evaluate(identity)
    return figure.reader == .equation ? figure.value : nil
  }
}
