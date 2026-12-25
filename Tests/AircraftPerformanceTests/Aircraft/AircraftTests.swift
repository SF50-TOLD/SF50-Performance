import Testing

@testable import AircraftPerformance

@Suite
struct `Airframe configurations` {
  private static let cases: [(Airframe, [ConfigurationID])] = [
    (.unstated, ["poh", "poh+flap-stc", "poh-b"]),
    (Airframe(serial: "TR150", embodied: []), ["poh"]),
    (Airframe(serial: "TR205"), ["poh-b"]),
    (Airframe(serial: "TR205", modelYear: 2019), []),
    // The supplement its kit requires is one the handbook alone lacks.
    (Airframe(embodied: ["flap-kit"]), ["poh+flap-stc", "poh-b"])
  ]

  @Test(arguments: cases)
  func `offers the configurations an airframe may fly`(
    airframe: Airframe,
    configurations: [ConfigurationID]
  ) throws {
    let package = try Fixtures.package("trainer")

    #expect(Aircraft.candidates(in: package, for: airframe) == configurations)
  }

  @Test(
    arguments: [
      ("seaplane", [:]),
      ("poh", ["floats": "amphibious"]),
      ("poh", ["tank": "tip"]),
      ("poh", ["flaps": "ten"])
    ] as [(ConfigurationID, Choices)]
  )
  func `refuses a configuration or equipment the package lacks`(
    configuration: ConfigurationID,
    equipment: Choices
  ) throws {
    let package = try Fixtures.package("trainer")

    let refusal = #expect(throws: Refusal.self) {
      try Aircraft(package: package, configuration: configuration, equipment: equipment)
    }
    #expect(refusal?.kind == .unknownSelection)
  }

  @Test
  func `refuses a configuration the airframe may not fly before asking or listing anything`() throws
  {
    let airplane = try Fixtures.aircraft(
      "trainer",
      "poh+flap-stc",
      airframe: Airframe(embodied: [])
    )
    let identities: Set<Identity> = ["takeoff/total-distance"]

    let refusals = [
      #expect(throws: Refusal.self) { try airplane.choices(for: identities) },
      #expect(throws: Refusal.self) { try airplane.options(for: identities) },
      #expect(throws: Refusal.self) { try airplane.requiredInputs(for: identities) }
    ]

    #expect(refusals.allSatisfy { $0?.kind == .ineffectiveSelection })
  }

  @Test
  func `lists the base document before the supplements`() throws {
    let airplane = try Fixtures.aircraft("trainer", "poh+flap-stc")

    #expect(airplane.documents.map(\.id) == ["poh", "flap-stc"])
  }
}
