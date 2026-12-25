import RealModule
import Testing

@testable import AircraftPerformance

/// A jet with a heavy-weight supplement, solved and interpolated results, and composites.
private enum Jet {
  static func read(
    _ identity: String,
    _ inputs: [String: Double],
    configuration: String = "afm",
    choices: [String: VariationChoice] = [:],
    mode: ReadMode = .interpolate,
    preference: TableReaderPreference = .lookup
  ) throws -> Reading {
    try Fixtures.package("jet").read(
      identity,
      inputs: inputs,
      choices: choices,
      configuration: configuration,
      mode: mode,
      preference: preference
    )
  }

  static func refusal(
    of identity: String,
    _ inputs: [String: Double],
    configuration: String = "afm",
    choices: [String: VariationChoice] = [:],
    mode: ReadMode = .interpolate,
    preference: TableReaderPreference = .lookup
  ) -> Refusal? {
    #expect(throws: Refusal.self) {
      try read(
        identity,
        inputs,
        configuration: configuration,
        choices: choices,
        mode: mode,
        preference: preference
      )
    }
  }
}

@Suite
struct `Solutions and interpolation bands` {
  @Test(arguments: [(3500.0, 9000.0), (3900, 9500)])
  func `solves for the weight a runway allows, up to the limit on it`(
    runway: Double,
    weight: Double
  ) throws {
    let solved = try Jet.read(
      "takeoff/field-length-limit-weight",
      ["runway-length": runway, "headwind": 0]
    )
    #expect(solved.value.isApproximatelyEqual(to: weight))
  }

  @Test
  func `refuses a runway too short for any weight`() {
    let refused = Jet.refusal(
      of: "takeoff/field-length-limit-weight",
      ["runway-length": 2900, "headwind": 0]
    )
    #expect(refused?.kind == .outsideEnvelope(.below))
  }

  @Test(arguments: [(ReadMode.interpolate, 58.56), (.grid, 64.8)])
  func `interpolates a segment between the segments at a band's ends`(
    mode: ReadMode,
    minutes: Double
  ) throws {
    let time = try Fixtures.package("jet").readSegment(
      "climb/time",
      inputs: ["weight": 9000, "altitude": 18_000, "isa-deviation": 20],
      start: ["weight": 9000, "altitude": 2000, "isa-deviation": 20],
      configuration: "afm",
      mode: mode,
      preference: .lookup
    )
    // Each end doubles only above 15,000 ft, and the warm day adds a fifth to the difference.
    #expect(time.value.isApproximatelyEqual(to: minutes))
    #expect(time.statuses == [.estimated])
  }

  @Test(arguments: [ReadMode.interpolate, .grid])
  func `answers yes within a band only where both its ends do`(mode: ReadMode) throws {
    let inputs: [String: Double] = ["weight": 9000, "altitude": 10_000]
    let met = try Jet.read("go-around/climb-gradient-met", inputs, mode: mode)
    #expect(met.value == 0)
  }

  @Test(
    arguments: [
      ("afm", 8000.0, 3110.0), ("afm+s1", 9000, 3460), ("afm+s1", 10_000, 3910)
    ]
  )
  func `corrects a produced figure by the documents its target is read from`(
    configuration: String,
    weight: Double,
    distance: Double
  ) throws {
    let reading = try Jet.read(
      "landing/distance-over-screen",
      ["weight": weight],
      configuration: configuration
    )
    #expect(reading.value.isApproximatelyEqual(to: distance))
  }

  @Test
  func `limits a combination to the documents its operands are read from`() throws {
    let inputs: [String: Double] = ["weight": 8000, "operational-factor": 1.2]
    let factored = try Jet.read("landing/field-length", inputs)
    #expect(factored.value.isApproximatelyEqual(to: 3732))

    let banded = Jet.refusal(
      of: "landing/field-length",
      ["weight": 9000, "operational-factor": 1.2],
      configuration: "afm+s1"
    )
    #expect(banded?.kind == .noData)
  }

  @Test
  func `gives a combination only in the configurations with its documents`() throws {
    let inputs: [String: Double] = ["weight": 8000, "operational-factor": 2]
    #expect(Jet.refusal(of: "landing/advisory-distance", inputs)?.kind == .noData)
    let supplemented = try Jet.read(
      "landing/advisory-distance",
      inputs,
      configuration: "afm+s1"
    )
    #expect(supplemented.value == 4000)
  }
}

@Suite
struct `Modifiers and limits` {
  @Test(arguments: [(7000.0, 8000.0, Refusal.Side.below), (11_000, 10_000, .above)])
  func `corrects no cruise figure beyond the limits of the correction`(
    weight: Double,
    limit: Double,
    side: Refusal.Side
  ) {
    let refused = Jet.refusal(
      of: "specific-range",
      ["altitude": 0, "weight": weight],
      preference: .preferEquation
    )
    #expect(refused?.kind == .outsideEnvelope(side))
    #expect(
      refused?.outsideInput
        == .init(variable: "weight", value: weight, nearest: limit, side: side)
    )
  }

  @Test(arguments: ["spoiler", "yaw-damper"])
  func `refuses to decrease a figure that has no limit`(failure: String) throws {
    let inputs: [String: Double] = ["altitude": 2000]
    #expect(try Jet.read("takeoff/limit-weight", inputs).value == .infinity)
    let refused = Jet.refusal(
      of: "takeoff/limit-weight",
      inputs,
      choices: ["failure": .one(failure)]
    )
    #expect(refused?.kind == .outsideEnvelope(.within))
  }

  @Test
  func `reads no basis for a share rounded to zero`() throws {
    // The basis is printed only up to 9000 lb.
    let level = try Jet.read("takeoff/ground-run", ["weight": 10_000, "slope": 2])
    #expect(level.value == 2600)

    let steep = Jet.refusal(of: "takeoff/ground-run", ["weight": 10_000, "slope": 20])
    #expect(steep?.kind == .outsideEnvelope(.above))
  }

  @Test
  func `takes nothing from a distance of zero by a fraction of it`() throws {
    let distance = try Jet.read("climb/distance", ["altitude": 0, "headwind": 10])
    #expect(distance.value == 0)
  }

  @Test(
    arguments: [
      ("takeoff/water-factor", ["depth": 1.5], 1.3, 1.4),
      ("cruise/range", ["altitude": 10_000, "headwind": 30], 560, 505)
    ] as [(String, [String: Double], Double, Double)]
  )
  func `reads a grid point on the side the table gives as worse`(
    identity: String,
    inputs: [String: Double],
    between: Double,
    atGridPoint: Double
  ) throws {
    #expect(try Jet.read(identity, inputs).value.isApproximatelyEqual(to: between))
    #expect(try Jet.read(identity, inputs, mode: .grid).value == atGridPoint)
  }

  @Test
  func `reads no grid point for an input the table gives no worse side`() {
    let refused = Jet.refusal(
      of: "cruise/range",
      ["altitude": 5000, "headwind": 0],
      mode: .grid
    )
    #expect(refused?.kind == .invalid)
  }

  @Test
  func `reads no equation at a bound for an input the table gives no worse side`() {
    let refused = Jet.refusal(
      of: "cruise/range",
      ["altitude": -2000, "headwind": 0],
      preference: .equationOnly
    )
    #expect(refused?.kind == .outsideEnvelope(.below))
  }

  @Test
  func `converts a calibrated airspeed to a true one`() throws {
    let warm = try Jet.read("climb/speed-climb-true", ["altitude": 0, "isa-deviation": 18])
    // At sea level only the temperature, 10 K above standard, separates the two.
    #expect(warm.value.isApproximatelyEqual(to: 250 * (298.15 / 288.15).squareRoot()))
    #expect(warm.unit == "ktas")
  }

  @Test
  func `checks a limit on a result against the figure it bounds`() throws {
    let long = try Jet.read("takeoff/field-length", ["weight": 9400, "headwind": 0])
    #expect(long.exceeded.map(\.name) == ["maximum-field-length"])
  }

  @Test(arguments: [(14_999.0, []), (15_000, ["maximum-climb-altitude"])] as [(Double, [String])])
  func `takes a strict limit's own number as beyond it`(
    altitude: Double,
    exceeded: [String]
  ) throws {
    let rate = try Jet.read("climb/rate", ["altitude": altitude], choices: ["icing": "off"])
    #expect(rate.exceeded.map(\.name) == exceeded)
  }

  @Test
  func `names the axes a figure needs chosen, only for the figures that do`() throws {
    let refused = Jet.refusal(of: "climb/rate", ["altitude": 0])
    #expect(refused?.kind == .unselected(axes: ["icing"]))
    #expect(try Jet.read("climb/speed", ["altitude": 0]).value == 160)
  }

  @Test
  func `can't judge a limit whose value needs a choice that isn't made`() throws {
    let inputs: [String: Double] = ["altitude": 10_000, "headwind": 0]
    let distance = try Jet.read("climb/distance", inputs)
    #expect(distance.value == 40)
    #expect(distance.exceeded.map(\.name) == ["maximum-anti-ice-altitude"])
    guard case .undetermined(10_000, _) = distance.exceeded.first?.excess else {
      Issue.record("\(distance.exceeded)")
      return
    }
  }

  @Test
  func `can't judge a limit on a figure that has no value`() throws {
    let speed = try Jet.read("landing/speed-ref", ["weight": 9000])
    #expect(speed.value == 105)
    #expect(speed.exceeded.map(\.name) == ["maximum-landing-distance"])
    guard case .undetermined(nil, _) = speed.exceeded.first?.excess else {
      Issue.record("\(speed.exceeded)")
      return
    }
  }

  @Test
  func `reads none of a refusal's tests after the first that fails`() throws {
    // The second test is on a distance the handbook alone doesn't give at this weight.
    let calm = try Jet.read("landing/speed-ref", ["weight": 9000, "gust-factor": 5])
    #expect(calm.value == 105)

    let gusty = Jet.refusal(
      of: "landing/speed-ref",
      ["weight": 10_000, "gust-factor": 25],
      configuration: "afm+s1"
    )
    #expect(gusty?.kind == .unsupportedSelection)
  }

  @Test
  func `applies a refusal of several values only to several`() {
    let refused = Jet.refusal(
      of: "climb/speed",
      ["altitude": 0],
      choices: ["failure": ["yaw-damper", "spoiler"]]
    )
    #expect(refused?.kind == .unsupportedSelection)
  }

  @Test
  func `leaves out the part of a schedule it has no data for`() throws {
    let low = try Fixtures.package("jet").readComposite(
      "climb/speed-schedule",
      inputs: ["altitude": 10_000],
      configuration: "afm",
      preference: .lookup
    )
    #expect(low["airspeed"]??.value == 250)
    #expect(low.keys.contains("mach"))
    #expect(low["mach"]?.map(\.value) == nil)
  }
}
