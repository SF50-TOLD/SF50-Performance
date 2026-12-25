import Foundation
import MeasurementKit
import Testing

@testable import AircraftPerformance

extension Commuter {
  /// A runway with its own available distances, in feet.
  fileprivate static func runway(length: Float, takeoffDistance: Float) -> RunwayInput {
    RunwayInput(
      id: "36",
      elevation: Measurement(value: 0, unit: .feet),
      trueHeading: Measurement(value: 0, unit: .degrees),
      gradient: 0,
      length: Measurement(value: Double(length), unit: .feet),
      takeoffRun: nil,
      takeoffDistance: Measurement(value: Double(takeoffDistance), unit: .feet),
      landingDistance: nil,
      surfaceType: .paved,
      notam: nil,
      airportVariation: Measurement(value: 0, unit: .degrees)
    )
  }

  fileprivate static func request(
    weight: Double = 2500,
    temperature: Double = 20,
    length: Float,
    takeoffDistance: Float? = nil,
    choices: Choices = [:]
  ) -> RunwayRequest {
    var request = request(weight: weight, temperature: temperature, choices: choices)
    request.runway = runway(length: length, takeoffDistance: takeoffDistance ?? length)
    return request
  }
}

private func pounds(_ weight: Double) -> Measurement<UnitMass> {
  Measurement(value: weight, unit: .pounds)
}

private func celsius(_ temperature: Double) -> Measurement<UnitTemperature> {
  Measurement(value: temperature, unit: .celsius)
}

extension LimitSearchResult {
  fileprivate var codes: [String] { notes.map(\.code) }
}

@Suite
struct `Limit searches` {
  @Test
  func `gives a weight that passes, one step more of which fails`() throws {
    let calculator = try Commuter.calculator()
    let request = Commuter.request(length: 5000, takeoffDistance: 1850)
    let result = calculator.maxTakeoffWeight(request)
    let limit = try #require(result.limit)
    func overruns(_ weight: Measurement<UnitMass>) -> Bool {
      var trial = request
      trial.loadout.weight = weight
      return calculator.takeoff(trial).notes.contains {
        $0.code == "takeoff_distance_exceeds_available"
      }
    }

    #expect(limit == pounds(2750))
    #expect(!overruns(limit))
    #expect(overruns(limit + pounds(50)))
    #expect(result.bindingConstraint == .fieldLength)
    #expect(result.range == 2000...3000)
    #expect(!result.isNonMonotonic)
    #expect(!result.codes.contains("takeoff_distance_exceeds_available"))
  }

  @Test(
    arguments: [
      (2500, 20, 3300, .accelerateStop, nil, 2750),
      (2800, 20, 9000, .climbLimitWeight, "takeoff/climb-limit-weight", 30)
    ] as [(Double, Double, Float, BindingConstraint, String?, Double)]
  )
  func `names what binds`(
    weight: Double,
    temperature: Double,
    length: Float,
    constraint: BindingConstraint,
    name: String?,
    limit: Double
  ) throws {
    let calculator = try Commuter.calculator()
    let request = Commuter.request(weight: weight, temperature: temperature, length: length)
    let (found, binding, limitName): (Double?, BindingConstraint?, String?)
    if constraint == .accelerateStop {
      let result = calculator.maxTakeoffWeight(request)
      (found, binding, limitName) = (
        result.limit?.value, result.bindingConstraint, result.limitName
      )
    } else {
      let result = calculator.maxTakeoffTemperature(request)
      (found, binding, limitName) = (
        result.limit?.value, result.bindingConstraint, result.limitName
      )
    }

    #expect(found == limit)
    #expect(binding == constraint)
    #expect(limitName == name)
  }

  @Test
  func `stops a go-around that doesn't meet its gradient`() throws {
    let result = try Commuter.calculator().maxLandingWeight(Commuter.request(length: 9000))

    #expect(result.limit == pounds(2500))
    #expect(result.bindingConstraint == .goAroundClimbGradient)
  }

  @Test
  func `flags a lighter weight that has lengths and fails`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          """
          weight,temperature,value
          2000,0,2000
          2000,40,2000
          2500,0,1700
          2500,40,1700
          3000,0,2000
          3000,40,2000
          """,
          to: "takeoff/distance-over-obstacle.csv",
          in: package
        )
      },
      { calculator in
        let request = Commuter.request(length: 9000, takeoffDistance: 1900)
        let result = calculator.maxTakeoffWeight(request)

        #expect(result.limit == pounds(2800))
        #expect(result.isNonMonotonic)
      }
    )
  }

  @Test
  func `doesn't flag light weights the package has no figure for`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "weight,temperature,value\n2500,0,1500\n2500,40,1900\n3000,0,1800\n3000,40,2200\n",
          to: "takeoff/distance-over-obstacle.csv",
          in: package
        )
      },
      { calculator in
        let result = calculator.maxTakeoffWeight(
          Commuter.request(length: 9000, takeoffDistance: 1900)
        )

        #expect(result.limit != nil)
        #expect(!result.isNonMonotonic)

        let none = calculator.maxTakeoffWeight(
          Commuter.request(length: 9000, takeoffDistance: 1000)
        )
        #expect(none.limit == nil)
        #expect(none.bindingConstraint == .fieldLength)
      }
    )
  }

  @Test(arguments: [20.0, 50])
  func `gives no limit in a wind beyond its limit, whether or not there are lengths`(
    temperature: Double
  ) throws {
    var request = Commuter.request(temperature: temperature, headwind: 15, windFrom: 180)
    request.runway = Commuter.request(length: 9000).runway
    let result = try Commuter.calculator().maxTakeoffWeight(request)

    #expect(result.limit == nil)
    #expect(result.bindingConstraint == .windLimit)
    #expect(result.limitName == "maximum-tailwind")
    #expect(result.codes.contains("tailwind_exceeds_limit"))
  }

  @Test
  func `binds the top of the range by the limit or the printed data that sets it`() throws {
    let calculator = try Commuter.calculator()
    let request = Commuter.request(length: 9000)

    let weight = calculator.maxTakeoffWeight(request)
    #expect(weight.limit == pounds(3000))
    #expect(weight.bindingConstraint == .structuralLimit)
    #expect(weight.limitName == "maximum-takeoff-weight")

    // From standard conditions, whose own temperature is no part of the search.
    var standard = request
    standard.conditions = Conditions()
    let temperature = calculator.maxTakeoffTemperature(standard)
    #expect(temperature.limit == celsius(40))
    #expect(temperature.bindingConstraint == .AFMData)
    #expect(temperature.limitName == nil)
  }

  @Test
  func `searches from the minimum weight given`() throws {
    let result = try Commuter.calculator()
      .maxTakeoffWeight(Commuter.request(length: 9000), minimumWeight: pounds(2525))

    #expect(result.range == 2525...3000)
  }

  @Test
  func `stops at a question`() throws {
    let result = try Commuter.calculator()
      .maxLandingWeight(Commuter.request(contamination: .wetRunway))

    #expect(result.limit == nil)
    #expect(result.bindingConstraint == nil)
    #expect(result.questions.map(\.axis) == ["braking-action"])
    #expect(result.codes.contains("choice_required"))
  }

  @Test
  func `stops at an input the condition's length lacks, naming it`() throws {
    try Commuter.withRequiredFactor(byDepth: [2: 1.6, 6: 2]) { calculator in
      let request = Commuter.request(
        contamination: .wetRunway,
        choices: ["braking-action": "good"]
      )
      let result = calculator.maxLandingWeight(request)

      #expect(result.limit == nil)
      #expect(result.bindingConstraint == .AFMData)
      #expect(result.limitName == "depth")
      #expect(result.questions.isEmpty)
      #expect(result.codes.contains("missing_input"))
    }
  }

  @Test
  func `judges a landing on a condition code by the length read by it, though there is no run`()
    throws
  {
    try Commuter.withRequiredFactorByCode { calculator in
      var request = Commuter.request(length: 3200)
      request.contamination = .rwyCC(3)
      let result = calculator.maxLandingWeight(request)

      #expect(result.limit == pounds(2500))
      #expect(result.bindingConstraint == .fieldLength)
      #expect(result.codes.contains("no_length_for_condition"))

      request.runway = Commuter.runway(surface: .turf)
      let onTurf = calculator.maxLandingWeight(request)
      #expect(onTurf.limit == nil)
      #expect(onTurf.bindingConstraint == .AFMData)
      #expect(onTurf.limitName == "rwycc")
      #expect(onTurf.codes.contains("no_length_for_condition"))
    }
  }

  @Test
  func `gives no limit on a runway a limit prohibits and the package has no length for`() throws {
    try Commuter.withoutWetTakeoffDistance(isProhibited: true) { calculator in
      let result = calculator.maxTakeoffWeight(Commuter.request(contamination: .wetRunway))

      #expect(result.limit == nil)
      #expect(result.bindingConstraint == .operatingLimit)
      #expect(result.limitName == "approved-contamination")
      #expect(result.codes.contains("no_length_for_condition"))
    }
  }

  @Test
  func `passes a limit weight that isn't known, noting it unchecked`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "temperature,value\n30,2800\n40,2500\n",
          to: "takeoff/climb-limit-weight.csv",
          in: package
        )
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: ["afm/takeoff/climb-limit-weight.csv": ["unbounded": [String: String]()]]
        )
      },
      { calculator in
        let result = calculator.maxTakeoffWeight(Commuter.request(length: 9000))

        #expect(result.limit == pounds(3000))
        #expect(result.codes.contains("limit_not_checked"))
      }
    )
  }

  @Test
  func `stops where a limit weight fails below the end of its chart`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "temperature,value\n20,3000\n30,2800\n",
          to: "takeoff/climb-limit-weight.csv",
          in: package
        )
      },
      { calculator in
        let result = calculator.maxTakeoffTemperature(
          Commuter.request(weight: 2900, length: 9000)
        )

        #expect(result.limit == celsius(25))
        #expect(result.bindingConstraint == .climbLimitWeight)
        #expect(result.limitName == "takeoff/climb-limit-weight")
        #expect(!result.codes.contains("limit_not_checked"))
      }
    )
  }

  @Test
  func `finds no temperature short of a limit weight's chart that fails throughout`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "temperature,value\n10,2600\n40,2400\n",
          to: "takeoff/climb-limit-weight.csv",
          in: package
        )
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: ["afm/takeoff/climb-limit-weight.csv": ["unbounded": [String: String]()]]
        )
      },
      { calculator in
        let result = calculator.maxTakeoffTemperature(
          Commuter.request(weight: 2700, length: 9000)
        )

        #expect(result.range == 0...40)
        #expect(result.limit == nil)
        #expect(result.bindingConstraint == .climbLimitWeight)
        #expect(result.limitName == "takeoff/climb-limit-weight")
      }
    )
  }

  @Test
  func `finds a lone temperature that works`() throws {
    try Commuter.withCalculator(
      editing: { package in
        let rows = [2000, 3000].flatMap { weight in
          [(0, 2000), (20, 2000), (21, 1000), (22, 2000), (40, 2000)].map { temperature, length in
            "\(weight),\(temperature),\(length)\n"
          }
        }
        try Commuter.write(
          "weight,temperature,value\n" + rows.joined(),
          to: "takeoff/distance-over-obstacle.csv",
          in: package
        )
      },
      { calculator in
        let result = calculator.maxTakeoffTemperature(
          Commuter.request(length: 9000, takeoffDistance: 1500)
        )

        #expect(result.limit == celsius(21))
        #expect(result.isNonMonotonic)
      }
    )
  }

  @Test
  func `searches past a weight or temperature given among the additional inputs`() throws {
    let calculator = try Commuter.calculator()
    let request = Commuter.request(weight: 2800, length: 5000, takeoffDistance: 1950)
    var overridden = request
    overridden.loadout.additionalInputs.set(.weight, pounds(2100))
    var overriddenTemperature = request
    overriddenTemperature.loadout.additionalInputs.set(.temperature, celsius(5))

    #expect(calculator.maxTakeoffWeight(overridden).limit == pounds(2900))
    #expect(calculator.maxTakeoffTemperature(overriddenTemperature).limit == celsius(27))
  }

  @Test
  func `searches the temperatures printed for what is checked`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "temperature,value\n-20,65\n55,75\n",
          to: "takeoff/speed-rotate.csv",
          in: package
        )
        let inputs = [["name": "temperature", "unit": "degC"]]
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: ["afm/takeoff/speed-rotate.csv": ["inputs": inputs]]
        )
      },
      { calculator in
        #expect(calculator.maxTakeoffTemperature(Commuter.request(length: 9000)).range == 0...40)
      }
    )
  }

  @Test
  func `searches the weights printed for the choices a length is worked out from`() throws {
    let lengths = ["ground-roll", "distance-over-obstacle"]
    let tables =
      lengths.map { "landing/\($0)" } + ["go-around/climb-gradient-met", "go-around/climb-rate"]
    let correction: [String: Any] = [
      "name": "light", "label": "light", "target": "landing/ground-roll", "operation": "fraction",
      "value": 0.1, "driver": NSNull(), "basis": NSNull(), "stage": 1, "when": [String: String](),
      "where": [["variable": "weight", "operator": "<=", "value": 2200]], "produces": NSNull(),
      "reference": "reference", "status": "approved", "sources": ["fixture"],
      "documents": [String]()
    ]
    try Commuter.withCalculator(
      editing: { package in
        let manifest = package.appending(path: "manifest.json")
        try Fixtures.edit(
          manifest,
          "tables",
          setting: Dictionary(
            uniqueKeysWithValues: tables.map {
              ("afm/\($0).csv", ["conditions": ["anti-ice": "off"]])
            }
          )
        )
        try Fixtures.edit(manifest) { root in
          let combinations = root["combinations"] as? [Any] ?? []
          root["combinations"] =
            combinations
            + lengths.map { length in
              [
                "name": "\(length)-on", "label": length, "produces": "landing/\(length)",
                "of": ["landing/\(length)"], "rule": "sum", "status": "approved",
                "sources": ["fixture"], "under": ["anti-ice": "off"], "when": ["anti-ice": "on"]
              ] as [String: Any]
            }
          root["modifiers"] = (root["modifiers"] as? [Any] ?? []) + [correction]
        }
      },
      { calculator in
        let result = calculator.maxLandingWeight(
          Commuter.request(length: 9000, choices: [.antiIce: "on"])
        )

        #expect(result.range == 2000...2900)
      }
    )
  }

  @Test
  func `reads a still-air length in a headwind for every weight tried`() throws {
    try withStillAirRun { calculator in
      var request = Commuter.request(headwind: 8)
      request.runway = Commuter.request(length: 9000).runway
      let result = calculator.maxLandingWeight(request)

      #expect(result.limit == pounds(2500))
      #expect(result.codes.contains("still_air_length"))
    }
  }
}
