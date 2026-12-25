import Foundation
import MeasurementKit
import RealModule
import Testing

@testable import AircraftPerformance

private func feet(_ value: Double) -> Measurement<UnitLength> {
  Measurement(value: value, unit: .feet)
}

private func level(
  _ altitude: Double,
  temperature: Double? = nil,
  wind: Double = 0,
  from direction: Double = 0
) -> ClimbLevel {
  ClimbLevel(
    altitude: feet(altitude),
    conditions: Conditions(
      windDirection: Measurement(value: direction, unit: .degrees),
      windSpeed: Measurement(value: wind, unit: .knots),
      temperature: temperature.map { Measurement(value: $0, unit: .celsius) }
    )
  )
}

private let loadout = Loadout(weight: Measurement(value: 2500, unit: .pounds))

private let antiIceOff = ClimbSchedule(choices: [.antiIce: "off"])

private func number<UnitType: Dimension>(
  _ value: Value<Measurement<UnitType>>,
  in unit: UnitType
) -> Double? {
  value.nominal?.converted(to: unit).value
}

private func isClose(_ value: Double?, to expected: Double) -> Bool {
  value?.isApproximatelyEqual(to: expected, relativeTolerance: 1e-3) ?? false
}

struct `Climb schedules` {
  @Test
  func `are those the climb figures differ by, the default first`() throws {
    let aircraft = try Commuter.aircraft()

    #expect(
      try aircraft.climbSchedules()
        == [antiIceOff, ClimbSchedule(choices: [.antiIce: "on"])]
    )
    #expect(
      try aircraft.climbSchedules(given: [.antiIce: "on"])
        == [ClimbSchedule(choices: [.antiIce: "on"])]
    )
  }
}

struct `Climb profiles` {
  private func profile(_ levels: [ClimbLevel], schedules: [ClimbSchedule] = [antiIceOff]) throws
    -> ClimbProfile
  {
    try Commuter.calculator().climbProfile(
      ClimbRequest(loadout: loadout, schedules: schedules, levels: levels)
    )
  }

  @Test
  func `reads each schedule, deriving the gradient from the rate and true airspeed`() throws {
    let takeoff = ClimbSchedule(phase: .takeoff)
    let profile = try profile([level(0, temperature: 20)], schedules: [antiIceOff, takeoff])
    let data = try #require(profile.levels.first?.climbData(for: antiIceOff))
    // 1,000 ft/min over 90 KCAS at sea level and 20 °C.
    let airspeed = 90 * (293.15 / 288.15).squareRoot()

    #expect(isClose(number(data.trueAirspeed, in: .knots), to: airspeed))
    #expect(
      isClose(
        number(data.gradient.value, in: .percent),
        to: 1000 * 60 / (6076.12 * airspeed) * 100
      )
    )
    #expect(data.gradient.statuses.contains(.estimated))
    #expect(
      number(profile.levels.first?.climbData(for: takeoff)?.rate.value ?? .invalid, in: .knots)
        != nil
    )
    #expect(!profile.notes.map(\.code).contains("runway_condition_length_substituted"))
  }

  @Test
  func `reads the wind turning the short way through north`() throws {
    let profile = try profile([
      level(0, wind: 10, from: 350),
      level(1000, wind: 20, from: 10)
    ])

    #expect(profile.levels.map(\.altitude) == [feet(0), feet(500), feet(1000)])
    #expect(isClose(profile.windDirection(at: feet(750))?.value, to: 5))
    #expect(isClose(profile.windSpeed(at: feet(500))?.value, to: 15))
  }

  @Test
  func `leaves a gap beside a level without a figure, which stops the climb`() throws {
    let profile = try profile([level(8000), level(12_000)])

    #expect(profile.gradient(at: feet(10_000), schedule: antiIceOff).nominal != nil)
    #expect(profile.gradient(at: feet(10_200), schedule: antiIceOff).nominal == nil)
    let gap = profile.firstGradientGap(from: feet(8000), to: feet(12_000), schedule: antiIceOff)
    #expect(gap?.altitude == feet(10_050))
    #expect(
      profile.bandsWithoutGradient(from: feet(8000), to: feet(12_000), schedule: antiIceOff)
        == [feet(10_050)...feet(12_000)]
    )
    #expect(profile.distance(from: feet(8000), to: feet(12_000), schedule: antiIceOff) == nil)
  }

  @Test
  func `gives a true airspeed its speed's uncertainty in proportion`() throws {
    try Commuter.withCalculator(
      reader: .preferEquation,
      editing: { package in
        try Fixtures.edit(
          package.appending(path: "manifest.json"),
          "tables",
          setting: ["afm/climb/speed-climb off.csv": ["equation": "speed-climb"]]
        )
        try Fixtures.edit(package.appending(path: "residuals.json")) { residuals in
          var errors = residuals["afm/climb/speed-climb off"] as? [String: Any] ?? [:]
          errors["overall_rmse"] = 2
          residuals["afm/climb/speed-climb off"] = errors
        }
        let equation: [String: Any] = [
          "version": "1.0", "name": "speed-climb", "type": "constant",
          "variables": [String](), "uncertainty_key": "afm/climb/speed-climb off",
          "equation": ["value": 90]
        ]
        try JSONSerialization.data(withJSONObject: equation)
          .write(to: package.appending(path: "afm/regressions/speed-climb.json"))
      },
      { calculator in
        let profile = calculator.climbProfile(
          ClimbRequest(loadout: loadout, schedules: [antiIceOff], levels: [level(8000)])
        )
        let data = try #require(profile.levels.first?.climbData(for: antiIceOff))
        guard case let .valueWithUncertainty(airspeed, uncertainty) = data.trueAirspeed else {
          Issue.record("\(data.trueAirspeed)")
          return
        }

        #expect(airspeed.value > 95)
        #expect(isClose(uncertainty.value, to: 2 * airspeed.value / 90))
      }
    )
  }

  @Test
  func `has no distance through an altitude it doesn't climb at`() {
    let schedule = ClimbSchedule()
    let level = { (altitude: Double, gradient: Double) in
      ClimbProfile.Level(
        altitude: feet(altitude),
        conditions: Conditions(),
        data: [
          schedule: ClimbProfile.ClimbData(
            gradient: ReportFigure(
              field: .climbGradient,
              identity: .climbClimbGradient,
              value: .value(Measurement(value: gradient, unit: .feetPerNauticalMile))
            ),
            rate: ReportFigure(
              field: .climbRate,
              identity: .climbClimbRate,
              value: .notAvailable
            ),
            speed: ReportFigure(
              field: .climbSpeed,
              identity: Identity(.climb, "speed-climb"),
              value: .notAvailable
            ),
            trueAirspeed: .notAvailable
          )
        ]
      )
    }
    let profile = ClimbProfile(levels: [level(5000, -10), level(0, 400)])

    #expect(profile.distance(from: feet(0), to: feet(4500), schedule: schedule) != nil)
    #expect(profile.distance(from: feet(0), to: feet(4900), schedule: schedule) == nil)
  }

  @Test
  func `integrates the gradient into distance and back`() throws {
    let profile = try profile([level(0), level(5000)])
    let distance = try #require(
      profile.distance(from: feet(1000), to: feet(3000), schedule: antiIceOff)
    )
    let middle = try #require(
      number(
        profile.gradient(at: feet(2000), schedule: antiIceOff),
        in: .feetPerNauticalMile
      )
    )

    let miles = distance.converted(to: .nauticalMiles).value
    #expect(miles.isApproximatelyEqual(to: 2000 / middle, relativeTolerance: 0.01))
    let reached = profile.altitude(after: distance, from: feet(1000), schedule: antiIceOff)
    #expect(reached?.value.isApproximatelyEqual(to: 3000, absoluteTolerance: 5) == true)
  }

  @Test
  func `says each assumption once, and nothing of the altitudes`() throws {
    let codes = try profile([level(0), level(5000)]).notes.map(\.code)

    #expect(codes.filter { $0 == "standard_temperature_assumed" }.count == 1)
    #expect(!codes.contains("pressure_altitude_from_field_elevation"))
  }

  @Test
  func `notes a limit exceeded level after level once`() throws {
    try Fixtures.withCopy(of: "commuter") { copy in
      try Fixtures.edit(copy.appending(path: "manifest.json")) { manifest in
        var limits = manifest["limits"] as? [Any] ?? []
        limits.append([
          "name": "maximum-altitude", "sources": ["fixture"], "conditions": [String: String](),
          "value": 3000, "unit": "ft", "bounds": "altitude", "side": "maximum",
          "identities": ["climb/climb-rate"], "where": [String](), "requires": [String](),
          "excludes": [String](), "if_given": false
        ])
        manifest["limits"] = limits
        var configurations = manifest["configurations"] as? [String: [String: Any]] ?? [:]
        configurations["afm"]?["limits"] = Array(limits.indices)
        manifest["configurations"] = configurations
      }
      let aircraft = try Aircraft(
        package: PerformancePackage(directory: copy),
        configuration: "afm"
      )

      let profile = PerformanceCalculator(aircraft: aircraft).climbProfile(
        ClimbRequest(loadout: loadout, schedules: [antiIceOff], levels: [level(0), level(5000)])
      )

      #expect(profile.notes.filter { $0.code == "elevation_outside_limits" }.count == 1)
    }
  }
}

struct `Time, fuel and distance to climb` {
  private static var headwindCorrection: [String: Any] {
    [
      "name": "climb-distance-headwind", "label": "headwind", "target": "climb/climb-distance",
      "operation": "fraction", "value": -0.1,
      "driver": [
        "variable": "headwind", "per": 10, "pivot": 0, "side": "above",
        "clamp": [NSNull(), NSNull()], "rounding": "continuous",
        "limits": [NSNull(), NSNull()], "unit": "kt"
      ],
      "basis": NSNull(), "stage": 1, "when": [String: String](), "where": [String](),
      "produces": NSNull(), "reference": "reference", "status": "approved",
      "sources": ["fixture"], "documents": [String]()
    ]
  }

  /// The climb from 2,000 to 7,000 ft in a wind from the north, the bottom's that of the top unless
  /// it is given.
  private func segment(
    of aircraft: Aircraft,
    wind: Double = 0,
    bottomWind: Double? = nil,
    course: Double? = nil
  ) -> ClimbTimeFuelDistance {
    PerformanceCalculator(aircraft: aircraft).timeFuelDistanceToClimb(
      ClimbSegmentRequest(
        loadout: loadout,
        from: level(2000, wind: bottomWind ?? wind),
        to: level(7000, wind: wind),
        course: course.map { Measurement(value: $0, unit: .degrees) }
      )
    )
  }

  /// The commuter with its climb distance printed for no headwind and no tailwind, under the names
  /// given, or refused as unsupported in either.
  private func withStillAirDistance(
    headwind: String,
    tailwind: String,
    isRefused: Bool,
    _ body: (Aircraft) throws -> Void
  ) throws {
    try Fixtures.withCopy(of: "commuter") { copy in
      let manifest = copy.appending(path: "manifest.json")
      let test = { (wind: String, comparison: String) in
        ["variable": wind, "operator": comparison, "value": 0] as [String: Any]
      }
      if isRefused {
        let refusal: [String: Any] = [
          "kind": "unsupported", "conditions": [String: String](),
          "identities": ["climb/climb-distance"], "reason": "Fixture: for still air",
          "sources": ["fixture"], "where": [["any_of": [test(headwind, ">"), test(tailwind, ">")]]]
        ]
        try Fixtures.add([refusal], to: "refusals", of: copy)
      } else {
        try Fixtures.edit(
          manifest,
          "tables",
          setting: [
            "afm/climb/climb-distance.csv": ["where": [test(headwind, "<="), test(tailwind, "<=")]]
          ]
        )
      }
      try Fixtures.edit(manifest) { root in
        var variables = root["variables"] as? [String: Any] ?? [:]
        for name in [headwind, tailwind] where variables[name] == nil {
          variables[name] = ["role": "input", "units": ["kt"], "conservative": NSNull()]
        }
        root["variables"] = variables
      }
      try body(
        Aircraft(package: PerformancePackage(directory: copy), configuration: "afm")
      )
    }
  }

  @Test
  func `are the figures between the two altitudes, the fuel by volume or by mass`() throws {
    let climb = try segment(of: Commuter.aircraft())

    #expect(isClose(number(climb.time.value, in: .minutes), to: 6.8))
    #expect(isClose(number(climb.fuelVolume.value, in: .gallons), to: 2.4))
    #expect(climb.fuelMass.value == .notAvailable)
    #expect(isClose(number(climb.distance.value, in: .nauticalMiles), to: 10.6))

    try Fixtures.withAircraft(
      "commuter",
      "afm",
      replacing: [(#""unit": "gal""#, #""unit": "lb""#)]
    ) { aircraft in
      let byMass = segment(of: aircraft)

      #expect(byMass.fuelVolume.value == .notAvailable)
      #expect(isClose(number(byMass.fuelMass.value, in: .pounds), to: 2.4))
    }
  }

  @Test
  func `are none between altitudes that aren't climbed between, saying why`() throws {
    try Commuter.withCalculator(
      editing: { package in
        try Commuter.write(
          "altitude,value\n0,9\n10000,5\n",
          to: "climb/climb-time.csv",
          in: package
        )
      },
      { calculator in
        let climb = { (bottom: Double, top: Double) in
          calculator.timeFuelDistanceToClimb(
            ClimbSegmentRequest(loadout: loadout, from: level(bottom), to: level(top))
          )
        }
        let (down, up) = (climb(7000, 2000), climb(2000, 7000))

        #expect(down.time.value == .notAvailable)
        #expect(down.fuelVolume.value == .notAvailable)
        #expect(down.distance.value == .notAvailable)
        #expect(
          down.notes.first { $0.code == "no_climb" }
            == PerformanceNote(
              kind: .noClimb(.topNotAboveBottom),
              fields: [.timeToClimb, .fuelToClimb, .distanceToClimb]
            )
        )
        #expect(up.time.value == .notAvailable)
        #expect(up.notes.first { $0.code == "no_climb" }?.kind == .noClimb(.lessAtTop))
        #expect(isClose(number(up.distance.value, in: .nauticalMiles), to: 10.6))
      }
    )
  }

  @Test(
    arguments: [
      ("headwind", "tailwind", false), ("headwind-at-altitude", "tailwind-at-altitude", false),
      ("headwind", "tailwind", true), ("headwind-at-altitude", "tailwind-at-altitude", true)
    ],
    [
      (20, nil, 0, .headwind), (20, nil, 180, .tailwind), (0, 20, 0, .headwind),
      (0, nil, 0, nil), (20, nil, 90, nil), (20, nil, nil, nil)
    ] as [(Double, Double?, Double?, PerformanceNote.WindDirectionAlong?)]
  )
  func `have no distance in a wind it isn't printed for, and keep the time and fuel`(
    names: (headwind: String, tailwind: String, isRefused: Bool),
    flown: (
      wind: Double, bottomWind: Double?, course: Double?,
      refused: PerformanceNote.WindDirectionAlong?
    )
  ) throws {
    try withStillAirDistance(
      headwind: names.headwind,
      tailwind: names.tailwind,
      isRefused: names.isRefused
    ) { aircraft in
      let climb = segment(
        of: aircraft,
        wind: flown.wind,
        bottomWind: flown.bottomWind,
        course: flown.course
      )
      let distance = number(climb.distance.value, in: .nauticalMiles)
      let refusals = climb.notes.filter { !$0.fields.isEmpty && $0.fields != [.speeds] }

      #expect(isClose(number(climb.time.value, in: .minutes), to: 6.8))
      #expect(isClose(number(climb.fuelVolume.value, in: .gallons), to: 2.4))
      if let refused = flown.refused {
        #expect(climb.distance.value == .notAvailable)
        #expect(
          refusals == [PerformanceNote(.noFigureInWind(refused), [.distanceToClimb])]
        )
      } else {
        #expect(isClose(distance, to: 10.6))
        #expect(!climb.notes.contains { $0.code == "no_figure_in_wind" })
      }
    }
  }

  @Test
  func `take the wind along the course, and none without one`() throws {
    try Fixtures.withCopy(of: "commuter") { copy in
      try Fixtures.edit(copy.appending(path: "manifest.json")) { manifest in
        let modifiers = manifest["modifiers"] as? [Any] ?? []
        manifest["modifiers"] = modifiers + [Self.headwindCorrection]
      }
      let aircraft = try Aircraft(
        package: PerformancePackage(directory: copy),
        configuration: "afm"
      )

      let into = segment(of: aircraft, wind: 20, course: 0)
      let across = segment(of: aircraft, wind: 20, course: 90)
      let still = segment(of: aircraft, wind: 20)

      #expect(isClose(number(into.distance.value, in: .nauticalMiles), to: 10.6 * 0.8))
      #expect(isClose(number(across.distance.value, in: .nauticalMiles), to: 10.6))
      #expect(isClose(number(still.distance.value, in: .nauticalMiles), to: 10.6))
      #expect(still.notes.map(\.code).contains("still_air_assumed"))
      #expect(!into.notes.map(\.code).contains("still_air_assumed"))
    }
  }
}
