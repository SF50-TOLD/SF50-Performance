import Foundation
import RealModule
import Testing

@testable import AircraftPerformance

/// A light single of two handbooks split by serial number, with a flap supplement.
private enum Trainer {
  static let calm: [String: Double] = [
    "weight": 2000, "temperature": 0, "headwind": 0, "tailwind": 0
  ]

  static func read(
    _ identity: String,
    _ changes: [String: Double] = [:],
    configuration: String = "poh",
    choices: [String: VariationChoice] = [:],
    modifiers: Bool = true,
    preference: TableReaderPreference = .lookup,
    limits: LimitPolicy = .warn
  ) throws -> Reading {
    try Fixtures.package("trainer").read(
      identity,
      inputs: calm.merging(changes) { $1 },
      choices: ["flaps": "ten"].merging(choices) { $1 },
      configuration: configuration,
      modifiers: modifiers,
      preference: preference,
      limits: limits
    )
  }

  static func refusal(
    of identity: String,
    _ changes: [String: Double] = [:],
    configuration: String = "poh",
    choices: [String: VariationChoice] = [:],
    airframe: Airframe = Airframe()
  ) -> Refusal? {
    #expect(throws: Refusal.self) {
      try Fixtures.package("trainer").evaluate(
        identity,
        inputs: calm.merging(changes) { $1 },
        choices: ["flaps": "ten"].merging(choices) { $1 },
        configuration: configuration,
        airframe: airframe
      )
    }
  }
}

@Suite
struct `Package selections` {
  @Test(
    arguments: [
      ("takeoff/ground-roll", [:], ["runway-surface": "soft"], .unsupportedSelection),
      ("takeoff/ground-roll", ["tailwind": 11], [:], .unextractedSelection),
      ("takeoff/ground-roll", [:], ["tank": "long"], .ineffectiveSelection),
      ("landing/ground-roll", [:], ["landing-flaps": "forty"], .ineffectiveSelection),
      ("takeoff/ground-roll", ["weight": 2600], ["runway-surface": "soft"], .unsupportedSelection)
    ] as [(String, [String: Double], [String: VariationChoice], Refusal.Kind)]
  )
  func `refuses as the package declares, ahead of any limit`(
    identity: String,
    inputs: [String: Double],
    choices: [String: VariationChoice],
    kind: Refusal.Kind
  ) {
    #expect(Trainer.refusal(of: identity, inputs, choices: choices)?.kind == kind)
  }

  @Test
  func `gives the identities a refusal excepts`() throws {
    let speed = try Trainer.read("landing/speed-approach", choices: ["runway-surface": "soft"])
    #expect(speed.value == 70)
  }

  @Test
  func `chooses the equipment an embodied modification fits`() throws {
    let selection = try Fixtures.package("trainer").resolve(
      [:],
      configuration: "poh",
      airframe: Airframe(embodied: ["fairings"])
    )
    #expect(selection.values["wheel"] == ["faired"])
    #expect(selection.origins["wheel"] == .embodied)
    #expect(selection.origins["tank"] == .baseline)
  }

  @Test(
    arguments: [
      ("poh", Airframe(serial: "TR205"), [:]),
      ("poh", Airframe(serial: "TR7B"), [:]),
      ("poh-b", Airframe(serial: "TR300", modelYear: 2019), [:]),
      ("poh", Airframe(embodied: []), ["wheel": "faired"]),
      ("poh", Airframe(embodied: ["flap-kit"]), [:])
    ] as [(String, Airframe, [String: VariationChoice])]
  )
  func `refuses what the stated airframe can't have`(
    configuration: String,
    airframe: Airframe,
    choices: [String: VariationChoice]
  ) {
    let refused = Trainer.refusal(
      of: "takeoff/ground-roll",
      configuration: configuration,
      choices: choices,
      airframe: airframe
    )
    #expect(refused?.kind == .ineffectiveSelection)
  }

  @Test(arguments: [(2100.0, 70.0), (2300, 75)])
  func `reads a superseding table only where its tests hold`(weight: Double, speed: Double) throws {
    let reading = try Trainer.read(
      "landing/speed-approach",
      ["weight": weight],
      configuration: "poh+flap-stc"
    )
    #expect(reading.value == speed)
  }
}

@Suite
struct `Package readings` {
  @Test
  func `gives a figure that is both a ceiling and a floor as approximate`() throws {
    let printed = try Trainer.read("takeoff/ground-roll", ["headwind": 10], modifiers: false)
    #expect(printed.statuses.isEmpty)
    #expect(printed.unit == "ft")

    let corrected = try Trainer.read("takeoff/ground-roll", ["headwind": 10])
    #expect(corrected.value.isApproximatelyEqual(to: 720))
    #expect(corrected.statuses == [.approximate])
    #expect(Set(corrected.contributions.map(\.name)) == ["headwind", "light-weight"])
  }

  @Test
  func `turns a ceiling into a floor where the figure falls as it rises`() throws {
    let air = try Trainer.read("takeoff/air-distance")
    #expect(air.value == 700)
    #expect(air.statuses == [.lowerBound])
  }

  @Test
  func `refuses to combine figures in different units`() {
    let refusal = #expect(throws: Refusal.self) { try Trainer.read("landing/mixed") }
    #expect(refusal?.kind == .invalid)
  }

  @Test
  func `reads the takeoff weight as the weight when it isn't given`() throws {
    #expect(try Trainer.read("takeoff/speed-rotate", ["weight": 2250]).value == 60)
    let given = try Trainer.read("takeoff/speed-rotate", ["takeoff-weight": 2500])
    #expect(given.value == 65)
  }

  @Test
  func `extrapolates by equation where lookup holds the printed edge`() throws {
    let cold: [String: Double] = ["temperature": -10]
    #expect(try Trainer.read("takeoff/ground-roll", cold).value == 800)

    let fitted = try Trainer.read("takeoff/ground-roll", cold, preference: .preferEquation)
    #expect(fitted.value.isApproximatelyEqual(to: 750))
    #expect(fitted.statuses.contains(.estimated))
  }

  @Test(
    arguments: [(nil, []), (1950, []), (2000, [.upperBound])] as [(Double?, Set<DataStatus>)]
  )
  func `gives a held weight's bound only to an equation read at the printed edge`(
    lightest: Double?,
    bounds: Set<DataStatus>
  ) throws {
    try Fixtures.withCopy(of: "trainer") { directory in
      var fields: [String: Any] = ["hold": ["weight": "below"], "conservative": ["weight": 1]]
      if let lightest { fields["extrapolation"] = ["weight": [lightest, NSNull()]] }
      try Fixtures.edit(
        directory.appending(path: "manifest.json"),
        "tables",
        setting: ["poh/takeoff/ground-roll.csv": fields]
      )
      let package = try PerformancePackage(directory: directory)
      func read(_ preference: TableReaderPreference) throws -> Reading {
        try package.read(
          "takeoff/ground-roll",
          inputs: Trainer.calm.merging(["weight": 1900]) { $1 },
          choices: ["flaps": "ten"],
          configuration: "poh",
          preference: preference
        )
      }

      #expect(try read(.lookup).statuses == [.upperBound])
      #expect(try read(.equationOnly).statuses == bounds.union([.estimated]))
    }
  }

  @Test(arguments: [(-40, 160), (nil, 140)] as [(Double?, Double)])
  func `reads an equation at its bounds together, or no further than it follows the table`(
    coldest: Double?,
    distance: Double
  ) throws {
    try Fixtures.withCopy(of: "trainer") { directory in
      try Fixtures.edit(
        directory.appending(path: "manifest.json"),
        "tables",
        setting: [
          "poh/takeoff/ground-roll.csv": [
            "conservative": ["weight": 1, "temperature": 1],
            "extrapolation": [
              "weight": [900, NSNull()], "temperature": [coldest as Any? ?? NSNull(), NSNull()]
            ]
          ]
        ]
      )
      let reading = try PerformancePackage(directory: directory).read(
        "takeoff/ground-roll",
        inputs: Trainer.calm.merging(["weight": 500, "temperature": -60]) { $1 },
        choices: ["flaps": "ten"],
        configuration: "poh",
        modifiers: false,
        preference: .equationOnly
      )

      #expect(reading.value.isApproximatelyEqual(to: distance))
    }
  }

  @Test
  func `blames the input an equation can't be read at where neither reader has a figure`() throws {
    try Fixtures.withCopy(of: "trainer") { directory in
      try Fixtures.edit(
        directory.appending(path: "manifest.json"),
        "tables",
        setting: [
          "poh/takeoff/ground-roll.csv": [
            "conservative": ["weight": 1, "temperature": 1],
            "extrapolation": ["weight": [1500, NSNull()], "temperature": [NSNull(), 40]]
          ]
        ]
      )
      let package = try PerformancePackage(directory: directory)

      let refused = #expect(throws: Refusal.self) {
        try package.read(
          "takeoff/ground-roll",
          inputs: Trainer.calm.merging(["weight": 1900, "temperature": 60]) { $1 },
          choices: ["flaps": "ten"],
          configuration: "poh",
          preference: .preferEquation
        )
      }

      #expect(refused?.outsideInput?.variable == "temperature")
      #expect(refused?.kind == .outsideEnvelope(.above))
    }
  }

  @Test
  func `records no limit exceeded in finding another limit's value`() throws {
    let reading = try Trainer.read("takeoff/ground-roll", ["crosswind": 20, "altitude": 9000])
    #expect(reading.exceeded.map(\.name) == ["maximum-crosswind"])
  }

  @Test
  func `can't judge a limit whose value is found beyond the limits on it`() throws {
    let reading = try Trainer.read("takeoff/ground-roll", ["crosswind": 10, "altitude": 9000])
    #expect(reading.exceeded.map(\.name) == ["maximum-crosswind"])
    guard case .undetermined(10, _) = reading.exceeded.first?.excess else {
      Issue.record("\(reading.exceeded)")
      return
    }
  }

  @Test
  func `refuses a figure it has none of beyond a limit for want of data`() {
    let warned = #expect(throws: Refusal.self) {
      try Trainer.read("takeoff/ground-roll", ["weight": 2600])
    }
    #expect(warned?.kind == .outsideEnvelope(.above))
    #expect(warned?.outsideInput?.variable == "weight")

    let refused = #expect(throws: Refusal.self) {
      try Trainer.read("takeoff/ground-roll", ["weight": 2600], limits: .refuse)
    }
    #expect(refused?.kind == .limit(name: "maximum-takeoff-weight"))
  }
}
