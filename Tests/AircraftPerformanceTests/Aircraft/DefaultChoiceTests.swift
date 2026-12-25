import Testing

@testable import AircraftPerformance

@Suite
struct `Default choices` {
  /// The crosswind for flaps up alone, where the takeoff lengths are for flaps ten.
  private let onlyFlapsUp: (declared: String, replacement: String) = {
    let table =
      "\"demonstrated-crosswind\",\n      \"unit\": \"kt\",\n      \"inputs\": [],\n      "
    return (
      declared: table + #""conditions": {}"#,
      replacement: table + #""conditions": {"flaps": "up"}"#
    )
  }()

  private func question(_ airplane: Aircraft, _ identity: Identity, given: Choices = [:])
    -> Refusal.Kind?
  {
    #expect(throws: Refusal.self) { try airplane.choices(for: [identity], given: given) }?.kind
  }

  @Test
  func `takes the one value with data`() throws {
    let resolved = try Fixtures.aircraft("trainer", "poh").choices(for: .takeoff)

    #expect(resolved.choices == ["flaps": "ten"])
    #expect(resolved.origins["flaps"] == .onlyValueWithData)
    #expect(resolved.origins["runway-surface"] == .baseline)
  }

  @Test
  func `asks where the value with data for the phase has none for what is asked`() throws {
    try Fixtures.withAircraft("trainer", "poh", replacing: [onlyFlapsUp]) { airplane in
      let asked = question(airplane, "takeoff/demonstrated-crosswind")
      let principal = try airplane.choices(for: [.takeoffGroundRoll])

      #expect(asked == .choiceRequired(axis: "flaps", values: ["up"]))
      #expect(principal.origins["flaps"] == .onlyValueWithData)
    }
  }

  @Test
  func `asks the same on a runway condition that the phase's lengths have no data for`() throws {
    let wet = "{\"runway-contamination\": \"wet\"},\n      \"identities\": "
    let onlyLengthsRefused = (
      declared: wet + #"["takeoff/*"]"#,
      replacement: wet + #"["takeoff/ground-roll", "takeoff/total-distance"]"#
    )

    try Fixtures.withAircraft(
      "trainer",
      "poh",
      replacing: [onlyFlapsUp, onlyLengthsRefused]
    ) { airplane in
      let given: Choices = ["runway-contamination": "wet"]

      let asked = question(airplane, "takeoff/demonstrated-crosswind", given: given)

      #expect(asked == .choiceRequired(axis: "flaps", values: ["up"]))
    }
  }

  @Test
  func `keeps the caller's choice over a default`() throws {
    let airplane = try Fixtures.aircraft("trainer", "poh")

    let resolved = try airplane.choices(for: .takeoff, given: ["flaps": "up"])

    #expect(resolved.selection["flaps"] == "up")
    #expect(resolved.origins["flaps"] == .caller)
  }

  @Test
  func `refuses a choice that differs from the airframe's equipment`() throws {
    let airplane = try Fixtures.aircraft("trainer", "poh", equipment: ["wheel": "faired"])

    let refusal = #expect(throws: Refusal.self) {
      try airplane.choices(for: .takeoff, given: ["wheel": "bare"])
    }
    #expect(refusal?.kind == .contradictorySelection)
  }

  @Test
  func `refuses a choice the airframe can't have before asking for another axis`() throws {
    let airframe = Airframe(serial: "TR150", embodied: ["flap-kit"])
    let airplane = try Fixtures.aircraft("trainer", "poh+flap-stc", airframe: airframe)

    let asked = question(airplane, "takeoff/total-distance")
    let refused = question(airplane, "takeoff/total-distance", given: ["tank": "long"])

    #expect(asked == .choiceRequired(axis: "technique", values: ["normal", "short-field"]))
    #expect(refused == .ineffectiveSelection)
  }

  @Test
  func `refuses a baseline the airframe can't have rather than ask for another axis`() throws {
    let airframe = Airframe(serial: "TR190", embodied: ["flap-kit"])
    let airplane = try Fixtures.aircraft("trainer", "poh+flap-stc", airframe: airframe)

    let refused = question(airplane, "takeoff/total-distance")
    let asked = question(airplane, "takeoff/total-distance", given: ["brakes": "disc"])

    #expect(refused == .ineffectiveSelection)
    #expect(asked == .choiceRequired(axis: "technique", values: ["normal", "short-field"]))
  }

  @Test(arguments: [[:], ["technique": "normal"]] as [Choices])
  func `refuses a baseline the airframe can't have wherever choices are completed`(given: Choices)
    throws
  {
    let airframe = Airframe(serial: "TR190", embodied: ["flap-kit"])
    let airplane = try Fixtures.aircraft("trainer", "poh+flap-stc", airframe: airframe)
    let distance: Set<Identity> = ["takeoff/total-distance"]
    func refusal<Found>(_ find: () throws -> Found) -> Refusal? {
      #expect(throws: Refusal.self) { try find() }
    }

    let settling = refusal { try airplane.choices(for: distance, given: given) }

    #expect(settling?.kind == .ineffectiveSelection)
    #expect(refusal { try airplane.options(for: distance, given: given) } == settling)
    #expect(refusal { try airplane.requiredInputs(for: distance, choices: given) } == settling)
  }

  @Test
  func `takes the equipment an embodied modification fits`() throws {
    let airframe = Airframe(embodied: ["fairings"])
    let airplane = try Fixtures.aircraft("trainer", "poh", airframe: airframe)

    let resolved = try airplane.choices(for: .takeoff)

    #expect(resolved.choices["wheel"] == "faired")
    #expect(resolved.origins["wheel"] == .embodied)
  }

  @Test
  func `asks for equipment nothing fixes, even with data for one value only`() throws {
    let airplane = try Fixtures.aircraft("jet", "afm")

    let asked = question(airplane, "climb/ferry-range")

    #expect(asked == .choiceRequired(axis: "tank", values: ["main", "ferry"]))
  }

  @Test
  func `asks for an axis an unselected refusal names, and for no figure it doesn't cover`() throws {
    let airplane = try Fixtures.aircraft("jet", "afm")

    let asked = question(airplane, "climb/rate")
    let speed = try airplane.choices(for: ["climb/speed"])

    #expect(asked == .choiceRequired(axis: "icing", values: ["off", "on"]))
    #expect(speed.selection["icing"] == nil)
  }

  @Test
  func `offers no value a limit prohibits where others with data are allowed`() throws {
    let airplane = try Fixtures.aircraft("jet", "afm")

    let icing = try airplane.options(for: ["climb/rate"]).first { $0.variation.axis == "icing" }

    let severe = icing?.options.first { $0.value == "severe" }

    #expect(severe?.availability == .available)
    #expect(severe?.prohibitions.map(\.name) == ["approved-icing"])
    #expect(
      question(airplane, "climb/rate") == .choiceRequired(axis: "icing", values: ["off", "on"])
    )
  }

  @Test
  func `takes the one value an unselected refusal's axis has data for`() throws {
    let resolved = try Fixtures.aircraft("jet", "afm").choices(for: ["climb/ceiling"])

    #expect(resolved.choices == ["anti-ice": "off"])
  }

  @Test
  func `meets an axis that only a table's test names`() throws {
    let resolved = try Fixtures.aircraft("jet", "afm").choices(for: ["icing-speed"])

    #expect(resolved.choices == ["icing": "on"])
  }

  @Test
  func `never takes a default that a limit on a selection excludes`() throws {
    let airplane = try Fixtures.aircraft("metric-twin", "standard")

    let dry = try airplane.choices(for: .takeoff)
    let slushy = try airplane.choices(for: .takeoff, given: ["runway-contamination": "slush"])

    #expect(dry.origins["flaps"] == .baseline)
    #expect(slushy.choices["flaps"] == "approach")
  }

  @Test
  func `asks before taking the only value with data where a limit prohibits it, naming the limit`()
    throws
  {
    let airplane = try Fixtures.aircraft("trainer", "poh")

    let refusal = try #require(
      #expect(throws: Refusal.self) {
        try airplane.choices(for: .takeoff, given: ["runway-surface": "dry-grass"])
      }
    )

    #expect(refusal.kind == .choiceRequired(axis: "flaps", values: ["ten"]))
    #expect(refusal.message.contains("ten is prohibited by flaps-on-grass"))
  }
}
