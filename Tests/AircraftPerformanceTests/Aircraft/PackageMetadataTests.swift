import Foundation
import Testing

@testable import AircraftPerformance

@Suite
struct `Package metadata` {
  @Test
  func `gives a configuration its own baseline, labels and values`() throws {
    let package = try Fixtures.package("metric-twin")

    let axes = package.variations(in: "cargo")
    let flaps = try #require(axes.first { $0.axis == .flaps })
    let surface = try #require(axes.first { $0.axis == .runwaySurface })

    #expect(axes.map(\.axis) == axes.map(\.axis).sorted())
    #expect(flaps.baseline == "approach")
    #expect(flaps.values.map(\.label) == ["Up", "Cargo approach"])
    #expect(surface.values.map(\.value) == ["dry", "wet", "short-grass"])
  }

  @Test(
    arguments: [
      ("weight", "lb"), ("isa-deviation", "degF"), ("v-ref", nil), ("kias", nil), ("cg", nil)
    ] as [(Variable, PackageUnit?)]
  )
  func `gives a unit to the inputs alone`(variable: Variable, unit: PackageUnit?) throws {
    #expect(try Fixtures.package("jet").unit(of: variable) == unit)
  }

  @Test
  func `lists every model an effectivity clause names`() throws {
    let manifest = try Fixtures.manifest(
      "trainer",
      replacing: #""models": []"#,
      with: #""models": ["T-2", "T-1"]"#
    )
    let url = try Fixtures.directory("trainer")
    try Fixtures.withTemporaryDirectory { directory in
      let copy = directory.appending(path: "trainer", directoryHint: .isDirectory)
      try FileManager.default.copyItem(at: url, to: copy)
      try Fixtures.write(manifest, as: "trainer", in: directory)

      #expect(try PerformancePackage(directory: copy).models == ["T-1", "T-2"])
    }
  }

  @Test
  func `gives the notes whose conditions the choices meet, apart from those that always apply`()
    throws
  {
    try Fixtures.withCopy(of: "trainer") { directory in
      let manifest = directory.appending(path: "manifest.json")
      try Fixtures.edit(manifest) { root in
        root["notes"] = [
          ["subject": "Always", "text": "Invented", "sources": ["fixture"], "conditions": [:]],
          ["subject": "Untexted", "sources": ["fixture"], "conditions": ["flaps": "ten"]],
          ["subject": "Both", "sources": [], "conditions": ["flaps": "ten", "tank": "long"]],
          ["subject": "Other", "sources": [], "conditions": ["flaps": "up"]]
        ]
      }
      try Fixtures.edit(
        manifest,
        "configurations",
        setting: ["poh": ["notes": [0, 1, 2, 3]]]
      )
      let aircraft = try Aircraft(
        package: PerformancePackage(directory: directory),
        configuration: "poh"
      )
      let choices = try aircraft.choices(for: [.takeoffGroundRoll], given: ["flaps": "ten"])

      let matching = aircraft.notes(matching: choices)

      #expect(aircraft.disclaimers.map(\.subject) == ["Always"])
      #expect(matching.map(\.subject) == ["Untexted"])
      #expect(matching.first?.text == nil)
    }
  }

  @Test
  func `takes the least height the tables read fix for their obstacle`() throws {
    try Fixtures.withCopy(of: "trainer") { directory in
      try Fixtures.edit(
        directory.appending(path: "manifest.json"),
        "tables",
        setting: [
          "poh/takeoff/total-distance.csv": ["obstacle": ["height": 50, "unit": "ft"]],
          "poh/landing/ground-roll.csv": ["obstacle": ["height": 15, "unit": "m"]],
          "poh/landing/speed-approach.csv": [
            "obstacle": ["input": "obstacle-height", "unit": "ft"]
          ]
        ]
      )
      let package = try PerformancePackage(directory: directory)

      #expect(
        package.screenHeight(among: [
          "poh/takeoff/total-distance.csv", "poh/landing/ground-roll.csv",
          "poh/landing/speed-approach.csv"
        ]) == Measurement(value: 15, unit: UnitLength.meters)
      )
      #expect(package.screenHeight(among: ["poh/takeoff/ground-roll.csv"]) == nil)
    }
  }

  @Test(
    arguments: [
      ("go-around/climb-rate", .goAround, "climb-rate"),
      ("approach-speed", nil, nil),
      ("cruise/speed", .cruise, "speed"),
      ("taxi/speed", nil, nil)
    ] as [(Identity, Phase?, String?)]
  )
  func `splits a canonical identity into its phase and quantity`(
    identity: Identity,
    phase: Phase?,
    quantity: String?
  ) {
    #expect(identity.phase == phase)
    #expect(identity.quantity == quantity)
  }

  @Test
  func `encodes a dictionary keyed by names as an object`() throws {
    let choices: [Axis: AxisValue] = [.flaps: "up"]

    let json = try JSONEncoder().encode(choices)

    #expect(String(data: json, encoding: .utf8) == #"{"flaps":"up"}"#)
  }
}
