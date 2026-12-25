import Foundation
import RealModule
import Testing

@testable import AircraftPerformance

struct ClimbProfileGeneratorTests {

  // MARK: - Helpers

  private func makeWindsAloft(
    altitudes: [Double] = [0, 5000, 10000, 15000, 20000]
  ) -> [ClimbProfileGenerator.WindsAloftObservation] {
    altitudes.map { alt in
      ClimbProfileGenerator.WindsAloftObservation(
        altitudeFt: alt,
        temperatureC: isaTemperature(altitudeFt: alt),
        windDirectionDeg: 270,
        windSpeedKts: 10
      )
    }
  }

  // MARK: - Basic generation

  @Test
  func `generate reads the charts at every forecast level and every 500 ft between`() throws {
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: makeWindsAloft(altitudes: [0, 5000, 7250]),
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )
    let expectedAltitudes = Array(stride(from: 0.0, through: 7000, by: 500)) + [7250]
    #expect(profile.dataPoints.map(\.altitudeFt) == expectedAltitudes)
  }

  @Test
  func `generate sorts data points by altitude`() throws {
    // Pass unsorted altitudes
    let winds = makeWindsAloft(altitudes: [10000, 0, 5000])
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )
    let altitudes = profile.dataPoints.map(\.altitudeFt)
    #expect(altitudes.first == 0 && altitudes.last == 10000)
    #expect(altitudes == altitudes.sorted())
  }

  // MARK: - Gradient values

  @Test
  func `regression gradients are positive`() throws {
    // The ice-contaminated charts stop at 10 °C, short of a standard day at sea level.
    let winds = makeWindsAloft(altitudes: [5000, 10000, 15000, 20000])
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 5500,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    // All gradient values should be positive for a light-weight aircraft at ISA
    for profileType: ClimbProfile.ProfileType in [
      .takeoff,
      .enrouteObstacle(antiIce: false),
      .enrouteObstacle(antiIce: true),
      .enroute(antiIce: false),
      .enroute(antiIce: true)
    ] {
      let g = try #require(profile.gradient(at: 5000, profile: profileType))
      #expect(g > 0, "Gradient should be positive for \(profileType)")
    }
  }

  @Test
  func `gradients decrease with altitude`() throws {
    let winds = makeWindsAloft()
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    let profileType: ClimbProfile.ProfileType = .enroute(antiIce: false)
    let gLow = try #require(profile.gradient(at: 0, profile: profileType))
    let gHigh = try #require(profile.gradient(at: 20000, profile: profileType))
    // At higher altitude, thinner air means worse climb performance
    #expect(gLow > gHigh)
  }

  // MARK: - Anti-ice effect

  @Test
  func `anti-ice reduces gradient`() throws {
    // The ice-contaminated charts stop at 10 °C, short of a standard day at sea level.
    let winds = makeWindsAloft(altitudes: [5000, 10000, 15000, 20000])
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    let normalGrad = try #require(
      profile.gradient(at: 5000, profile: .enroute(antiIce: false))
    )
    let iceGrad = try #require(
      profile.gradient(at: 5000, profile: .enroute(antiIce: true))
    )
    // Anti-ice should reduce gradient (worse climb performance)
    #expect(normalGrad > iceGrad)
  }

  @Test
  func `obstacle gradient differs between normal and anti-ice`() throws {
    // The ice-contaminated charts stop at 10 °C, short of a standard day at sea level.
    let winds = makeWindsAloft(altitudes: [5000, 10000, 15000, 20000])
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    let normalGrad = try #require(
      profile.gradient(at: 5000, profile: .enrouteObstacle(antiIce: false))
    )
    let iceGrad = try #require(
      profile.gradient(at: 5000, profile: .enrouteObstacle(antiIce: true))
    )
    // The obstacle climb ice gradient should never exceed the normal gradient
    // (delta polynomial guarantees ice <= normal). They may be equal when the
    // delta clamps to zero.
    #expect(iceGrad <= normalGrad)
  }

  // MARK: - Constant speeds

  @Test
  func `takeoff speed is constant`() throws {
    let winds = makeWindsAloft()
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    // Takeoff IAS at sea level: TAS ~= IAS at sea level ISA
    // The data point IAS should be 91 KIAS
    for dp in profile.dataPoints {
      let climbData = dp.climbData(for: .takeoff)
      #expect(
        climbData.indicatedAirspeedKts.nominal?.isApproximatelyEqual(
          to: 91,
          absoluteTolerance: 0.001
        ) == true
      )
    }
  }

  @Test
  func `obstacle speed is constant`() throws {
    let winds = makeWindsAloft()
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    for dp in profile.dataPoints {
      let normal = dp.climbData(for: .enrouteObstacle(antiIce: false))
      let ice = dp.climbData(for: .enrouteObstacle(antiIce: true))
      #expect(
        normal.indicatedAirspeedKts.nominal?.isApproximatelyEqual(
          to: 120,
          absoluteTolerance: 0.001
        ) == true
      )
      #expect(
        ice.indicatedAirspeedKts.nominal?.isApproximatelyEqual(
          to: 120,
          absoluteTolerance: 0.001
        ) == true
      )
    }
  }

  // MARK: - Wind data

  @Test
  func `wind data is preserved`() throws {
    let winds = [
      ClimbProfileGenerator.WindsAloftObservation(
        altitudeFt: 5000,
        temperatureC: 5,
        windDirectionDeg: 270,
        windSpeedKts: 25
      )
    ]
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    let dir = try #require(profile.windDirection(at: 5000))
    #expect(dir.isApproximatelyEqual(to: 270, absoluteTolerance: 0.001))

    let spd = try #require(profile.windSpeed(at: 5000))
    #expect(spd.isApproximatelyEqual(to: 25, absoluteTolerance: 0.001))
  }

  @Test
  func `regression offers no climb where the AFM shows a descent`() throws {
    // AFM p. 5-63: ice contaminated, 30,000 ft, −40 °C, 6000 lb is −79 ft/NM.
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: [
        .init(altitudeFt: 30_000, temperatureC: -40, windDirectionDeg: 0, windSpeedKts: 0)
      ],
      weightLb: 6000,
      aircraft: .sf50(.g2(updatedThrustSchedule: false)),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    let gradient = profile.dataPoints[0].climbData(for: .enroute(antiIce: true)).gradientFtPerNM
    #expect(gradient.nominal == nil)
  }

  @Test
  func `regression offers no takeoff or obstacle climb above their charts`() throws {
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: makeWindsAloft(altitudes: [5000, 20000, 30000]),
      weightLb: 5500,
      aircraft: .sf50(.g2Plus),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    let low = try #require(profile.dataPoints.first), high = try #require(profile.dataPoints.last)
    #expect(low.climbData(for: .takeoff).gradientFtPerNM.nominal != nil)
    #expect(low.climbData(for: .enrouteObstacle(antiIce: false)).gradientFtPerNM.nominal != nil)
    #expect(high.climbData(for: .takeoff).gradientFtPerNM.nominal == nil)
    #expect(high.climbData(for: .enrouteObstacle(antiIce: false)).gradientFtPerNM.nominal == nil)
  }

  // MARK: - Tabular mode

  @Test
  func `tabular mode produces valid profile`() throws {
    let winds = makeWindsAloft()
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: false
    )

    let g = try #require(profile.gradient(at: 5000, profile: .enroute(antiIce: false)))
    #expect(g > 0)
  }

  @Test
  func `tabular obstacle climb reads the AFM obstacle table`() throws {
    // AFM p. 5-40: obstacle climb, 0 ft, 10 °C, 6000 lb is 1008 ft/NM.
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: [.init(altitudeFt: 0, temperatureC: 10, windDirectionDeg: 0, windSpeedKts: 0)],
      weightLb: 6000,
      aircraft: .sf50(.g2(updatedThrustSchedule: false)),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: false
    )

    let gradient = profile.dataPoints[0].climbData(for: .enrouteObstacle(antiIce: false))
      .gradientFtPerNM
    #expect(gradient == .value(1008))
  }

  @Test
  func `tabular profile reaches the edge of a chart below a forecast level above it`() throws {
    // The obstacle chart stops at 14,000 ft; the forecast's next level is 18,000 ft.
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: [
        .init(altitudeFt: 9000, temperatureC: 5, windDirectionDeg: 300, windSpeedKts: 31),
        .init(altitudeFt: 12000, temperatureC: -1, windDirectionDeg: 305, windSpeedKts: 39),
        .init(altitudeFt: 18000, temperatureC: -14, windDirectionDeg: 315, windSpeedKts: 52)
      ],
      weightLb: 5500,
      aircraft: .sf50(.g2(updatedThrustSchedule: false)),
      seaLevelPressureInHg: 30.12,
      useRegressionModel: false
    )

    #expect(profile.gradient(at: 13_750, profile: .enrouteObstacle(antiIce: false)) != nil)
    #expect(profile.gradient(at: 14_250, profile: .enrouteObstacle(antiIce: false)) == nil)
  }

  // MARK: - Weights off the charts

  /// The climb charts start at 4,500 lb, which a light SF50 lands below.
  private func makeProfile(
    weightLb: Double,
    useRegressionModel: Bool,
    aircraft: Aircraft = .sf50(.g2(updatedThrustSchedule: false))
  ) throws -> ClimbProfile {
    try ClimbProfileGenerator.generate(
      windsAloft: makeWindsAloft(altitudes: [2000, 5000, 10000]),
      weightLb: weightLb,
      aircraft: aircraft,
      seaLevelPressureInHg: 29.92,
      useRegressionModel: useRegressionModel
    )
  }

  @Test(arguments: [
    Aircraft.sf50(.g1), .sf50(.g2(updatedThrustSchedule: false)), .sf50(.g2Plus)
  ])
  func `regression climbs better the lighter the aircraft is, below the lightest charted weight`(
    aircraft: Aircraft
  ) throws {
    let weightsLb = [4500.0, 4300, 4100, 3900, 3700]
    let profiles = try weightsLb.map {
      try makeProfile(weightLb: $0, useRegressionModel: true, aircraft: aircraft)
    }

    for profileType: ClimbProfile.ProfileType in [
      .takeoff,
      .enrouteObstacle(antiIce: false),
      .enrouteObstacle(antiIce: true),
      .enroute(antiIce: false),
      .enroute(antiIce: true)
    ] {
      for altitudeFt in [5000.0, 10000] {
        let gradients = try profiles.map {
          try #require($0.gradient(at: altitudeFt, profile: profileType))
        }
        #expect(
          zip(gradients, gradients.dropFirst()).allSatisfy(<),
          "\(profileType) at \(altitudeFt) ft: \(gradients)"
        )
      }
    }
  }

  @Test
  func `tabular holds a light aircraft at the lightest charted weight, and marks the figure`()
    throws
  {
    let light = try makeProfile(weightLb: 4200, useRegressionModel: false),
      lightestCharted = try makeProfile(weightLb: 4500, useRegressionModel: false)

    for profileType: ClimbProfile.ProfileType in [
      .takeoff, .enrouteObstacle(antiIce: false), .enroute(antiIce: false)
    ] {
      let charted = try #require(lightestCharted.gradient(at: 5000, profile: profileType))
      #expect(light.gradient(at: 5000, profile: profileType) == charted)
      let point = try #require(light.dataPoints.first { $0.altitudeFt == 5000 })
      #expect(
        point.climbData(for: profileType).gradientFtPerNM == .offscaleLow(clamped: charted)
      )
    }
  }

  @Test(arguments: [true, false])
  func `neither model offers a climb above the heaviest charted weight`(useRegressionModel: Bool)
    throws
  {
    let profile = try makeProfile(weightLb: 6100, useRegressionModel: useRegressionModel)
    let profileType = ClimbProfile.ProfileType.enrouteObstacle(antiIce: false)

    let gap = try #require(profile.firstGradientGap(from: 5000, to: 6000, profile: profileType))
    #expect(gap.reason == .offscaleHigh(clamped: nil))
    #expect(profile.uncoveredWeight(for: profileType) == .aboveHeaviest(chartedLb: 6000))
  }

  @Test(arguments: [true, false])
  func `the profile names the charted weight a light aircraft is below`(useRegressionModel: Bool)
    throws
  {
    let profileType = ClimbProfile.ProfileType.enrouteObstacle(antiIce: false)
    let light = try makeProfile(weightLb: 4200, useRegressionModel: useRegressionModel),
      charted = try makeProfile(weightLb: 5000, useRegressionModel: useRegressionModel)

    #expect(light.uncoveredWeight(for: profileType) == .belowLightest(chartedLb: 4500))
    #expect(charted.uncoveredWeight(for: profileType) == nil)
  }

  @Test
  func `regression names the side of the charts a temperature is off`() throws {
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: [.init(altitudeFt: 0, temperatureC: 55, windDirectionDeg: 0, windSpeedKts: 0)],
      weightLb: 5000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )
    #expect(
      profile.dataPoints[0].climbData(for: .takeoff).gradientFtPerNM == .offscaleHigh(clamped: nil)
    )
  }

  // MARK: - Reasonable values

  @Test
  func `gradient values are reasonable`() throws {
    let winds = makeWindsAloft(altitudes: [0, 5000, 10000])
    let profile = try ClimbProfileGenerator.generate(
      windsAloft: winds,
      weightLb: 6000,
      aircraft: .sf50(.g1),
      seaLevelPressureInHg: 29.92,
      useRegressionModel: true
    )

    // Enroute climb gradients should be in a reasonable range (100-800 ft/NM)
    for alt in [0.0, 5000.0, 10000.0] {
      let g = try #require(profile.gradient(at: alt, profile: .enroute(antiIce: false)))
      #expect(g > 100, "Gradient at \(alt) ft should be > 100 ft/NM")
      #expect(g < 800, "Gradient at \(alt) ft should be < 800 ft/NM")
    }
  }
}

/// The rule for what a synthesized column may borrow from the surface.
///
/// Where no winds aloft forecast covers the flight, the column is calm — and only a temperature the
/// pilot entered is carried up it.
struct SynthesizedColumnTests {

  private static let fieldElevation = Measurement(value: 0, unit: UnitLength.feet)

  /// Fifteen degrees above standard at sea level.
  private static let hotEntered = Conditions(temperature: .init(value: 30, unit: .celsius))

  private func column(conditions: Conditions) -> [ClimbProfileGenerator.WindsAloftObservation] {
    ClimbProfileGenerator.standardObservations(
      conditions: conditions,
      fieldElevation: Self.fieldElevation
    )
  }

  @Test
  func `carries an entered temperature up the column as a deviation from standard`() throws {
    let column = column(conditions: Self.hotEntered)

    for observation in column {
      let standard = isaTemperature(altitudeFt: observation.altitudeFt)
      #expect(
        observation.temperatureC.isApproximatelyEqual(to: standard + 15, absoluteTolerance: 0.01),
        "Expected ISA+15 at \(observation.altitudeFt) ft"
      )
    }
  }

  /// The wall the whole design rests on: a wind the pilot typed in describes the surface and
  /// nothing above it, however much the temperature beside it is allowed to travel.
  @Test
  func `never carries an entered wind aloft, however hot the entered day`() {
    let windy = Conditions(
      windDirection: .init(value: 270, unit: .degrees),
      windSpeed: .init(value: 35, unit: .knots),
      temperature: .init(value: 30, unit: .celsius)
    )

    #expect(column(conditions: windy).allSatisfy { $0.windSpeedKts == 0 })
  }

  @Test
  func `leaves a downloaded surface temperature at the surface`() throws {
    let downloaded = Conditions(
      validTime: .init(start: .now, duration: 3600),
      providers: .NWS,
      windDirection: .init(value: 350, unit: .degrees),
      windSpeed: .init(value: 15, unit: .knots),
      temperature: .init(value: 30, unit: .celsius),
      dewpoint: nil,
      seaLevelPressure: .init(value: 30.05, unit: .inchesOfMercury)
    )
    let column = column(conditions: downloaded)
    let surface = try #require(column.first)

    #expect(surface.temperatureC.isApproximatelyEqual(to: 30, absoluteTolerance: 0.01))
    for observation in column.dropFirst() {
      let standard = isaTemperature(altitudeFt: observation.altitudeFt)
      #expect(
        observation.temperatureC.isApproximatelyEqual(to: standard, absoluteTolerance: 0.01),
        "Expected standard temperature at \(observation.altitudeFt) ft"
      )
    }
  }
}

extension SynthesizedColumnTests {

  /// A field high enough that sea level's standard temperature is visibly wrong for it.
  private static var mountainField: Measurement<UnitLength> { .init(value: 7800, unit: .feet) }

  @Test
  func `starts a standard column from the standard temperature at the field, not at sea level`()
    throws
  {
    let column = ClimbProfileGenerator.standardObservations(
      conditions: .init(),
      fieldElevation: Self.mountainField
    )
    let surface = try #require(column.first)

    #expect(
      surface.temperatureC.isApproximatelyEqual(
        to: isaTemperature(altitudeFt: 7800),
        absoluteTolerance: 0.01
      )
    )
  }

  @Test
  func `carries nothing aloft when entered weather names no temperature`() {
    let noTemperature = Conditions(windSpeed: .init(value: 10, unit: .knots))
    let column = ClimbProfileGenerator.standardObservations(
      conditions: noTemperature,
      fieldElevation: Self.mountainField
    )

    for observation in column {
      #expect(
        observation.temperatureC.isApproximatelyEqual(
          to: isaTemperature(altitudeFt: observation.altitudeFt),
          absoluteTolerance: 0.01
        ),
        "Expected standard temperature at \(observation.altitudeFt) ft"
      )
    }
  }
}
