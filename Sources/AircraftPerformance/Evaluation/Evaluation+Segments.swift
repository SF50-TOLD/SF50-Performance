extension Evaluation {
  /// A cumulative identity's running value between `origin`'s inputs and this calculation's. Within
  /// an interpolation's band it is interpolated between the segments read at the band's ends.
  func segment(
    _ identity: String,
    origin: Self,
    pins: Pins = [:],
    until: Int? = nil
  ) throws(Refusal) -> QualifiedValue {
    try refuse(identity, pins: pins, and: [origin])
    let band = try segmentBand(identity, origin: origin, pins: pins)
    let tables =
      band == nil ? try cumulativeTables(identity, origin: origin, pins: pins) : nil
    if pins.isEmpty {
      try enforce(identity)
      try origin.enforce(identity)
    }
    let result: QualifiedValue
    if let band {
      result = try interpolated(band, pins: pins) { end, pinned throws(Refusal) in
        let value = try end.variable(band.variable, pins: pinned)
        let (start, _) = try origin.end(band, value: value, pins: pins)
        return try end.segment(identity, origin: start, pins: pinned, until: until)
      }
    } else if let tables {
      result = try tableSegment(identity, tables: tables, origin: origin, pins: pins, until: until)
    } else {
      throw missing(identity)
    }
    if pins.isEmpty, until == nil { try enforceResult(identity, result) }
    return result
  }

  /// The interpolation that gives a segment, if any, whose input the segment must not change.
  private func segmentBand(_ identity: String, origin: Self, pins: Pins) throws(Refusal)
    -> Interpolation?
  {
    let band = try band(identity, pins: pins)
    for entry in [band, try origin.band(identity, pins: pins)].compactMap(\.self) {
      let end = try variable(entry.variable, pins: pins)
      guard end == (try origin.variable(entry.variable, pins: pins)) else {
        throw Refusal(
          .invalid,
          "\(identity): a segment can't change \(entry.variable), which \(entry.name) interpolates it in"
        )
      }
    }
    return band
  }

  /// The cumulative tables that give an identity here and at `origin`.
  private func cumulativeTables(_ identity: String, origin: Self, pins: Pins) throws(Refusal)
    -> (end: PackageTable, start: PackageTable)
  {
    let end = try table(identity, pins: pins)
    let start = try origin.table(identity, pins: pins)
    if end == nil || start == nil,
      package.tables.contains(where: { $0.identity == identity && $0.datum != nil })
    {
      throw missing(identity)
    }
    guard let end, let start, end.datum != nil, start.datum != nil else {
      throw Refusal(
        .invalid,
        "\(identity) has no cumulative table here, so it has no value between two points"
      )
    }
    return (end, start)
  }

  /// An identity's running value between two points of its tables: the difference of the figures the
  /// modifiers that correct each end leave at each, then its other modifiers applied once to that
  /// difference.
  private func tableSegment(
    _ identity: String,
    tables: (end: PackageTable, start: PackageTable),
    origin: Self,
    pins: Pins,
    until: Int?
  ) throws(Refusal) -> QualifiedValue {
    let own = outputModifiers(identity)
    let atEnds = own.filter(\.correctsEachEnd)
    var difference = try run(
      atEnds,
      start: try lookup(tables.end, pins: pins),
      pins: pins,
      until: until
    )
    let (atOrigin, originTrace) = try traced { () throws(Refusal) in
      try origin.run(
        atEnds,
        start: try origin.lookup(tables.start, pins: pins),
        pins: pins,
        until: until
      )
    }
    try refuseHeldStart(of: tables.start, origin: origin, pins: pins)
    record { $0.merge(originTrace.withoutContributions) }
    difference.value -= atOrigin.value
    return try run(
      own.filter { !$0.correctsEachEnd },
      start: difference.joined(atOrigin.toward(-1)),
      pins: pins,
      until: until,
      origin: origin
    )
  }

  /// Refuses a segment whose start the table's equation was held short of in an input that changes
  /// along the segment. The figure there is subtracted, so one that performs too well at the start
  /// makes the segment too short.
  private func refuseHeldStart(of table: PackageTable, origin: Self, pins: Pins) throws(Refusal) {
    let held = origin.readings.value.equations[table.key]?.clamped ?? []
    guard !held.isEmpty else { return }
    let start = try origin.point(of: table, pins: pins).map(\.value)
    let end = try? point(of: table, pins: pins).map(\.value)
    let edge = try table.edgePoint(start)
    for (index, name) in table.inputs.enumerated() where end?[index] != start[index] {
      guard let input = held.first(where: { $0.variable.rawValue == name }) else { continue }
      throw Refusal(
        .outsideEnvelope(input.side),
        "\(table.key) describes no start at \(name) \(start[index].formatted), beyond \(input.heldAt.formatted)",
        outsideInput: .init(
          variable: name,
          value: start[index],
          nearest: edge[index],
          side: input.side,
          given: input.given
        )
      )
    }
  }
}
