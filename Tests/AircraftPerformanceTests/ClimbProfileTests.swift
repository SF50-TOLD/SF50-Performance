import Foundation
import RealModule
import Testing

@testable import AircraftPerformance

struct ClimbProfileTests {

  // MARK: - Helpers

  /// Default profile type used by most tests.
  private let defaultProfile: ClimbProfile.ProfileType = .enroute(antiIce: false)

  /// Creates a uniform ClimbData with the given gradient and 170 KIAS.
  private func uniformClimbData(gradientFtPerNM: Double) -> ClimbProfile.ClimbData {
    .init(gradientFtPerNM: .value(gradientFtPerNM), indicatedAirspeedKts: .value(170))
  }

  /// Creates a simple profile with given gradient, ISA temps, zero wind, 170 KIAS.
  private func makeProfile(
    gradientFtPerNM: Double,
    altitudes: [Double] = [0, 5000, 10000],
    windDirectionDeg: Double = 0,
    windSpeedKts: Double = 0,
    seaLevelPressureInHg: Double = 29.92
  ) -> ClimbProfile {
    let dataPoints = altitudes.map { alt in
      let cd = uniformClimbData(gradientFtPerNM: gradientFtPerNM)
      return ClimbProfile.DataPoint(
        altitudeFt: alt,
        outsideAirTemperatureC: 15.0 - alt * 0.00198,
        windDirectionDeg: windDirectionDeg,
        windSpeedKts: windSpeedKts,
        takeoff: cd,
        enrouteObstacle: cd,
        enrouteObstacleAntiIce: cd,
        enroute: cd,
        enrouteAntiIce: cd
      )
    }
    return ClimbProfile(dataPoints: dataPoints, seaLevelPressureInHg: seaLevelPressureInHg)
  }

  /// Creates a profile with varying gradients at specific altitudes.
  private func makeVaryingProfile(
    _ pairs: [(altitudeFt: Double, gradientFtPerNM: Double)]
  ) -> ClimbProfile {
    makeProfile(pairs.map { (altitudeFt: $0.altitudeFt, gradient: .value($0.gradientFtPerNM)) })
  }

  /// Creates a profile from altitude/gradient pairs, where a gradient may be a refusal rather
  /// than a figure.
  private func makeProfile(
    _ pairs: [(altitudeFt: Double, gradient: Value<Double>)]
  ) -> ClimbProfile {
    let dataPoints = pairs.map { pair in
      let cd = ClimbProfile.ClimbData(
        gradientFtPerNM: pair.gradient,
        indicatedAirspeedKts: .value(170)
      )
      return ClimbProfile.DataPoint(
        altitudeFt: pair.altitudeFt,
        outsideAirTemperatureC: 15.0 - pair.altitudeFt * 0.00198,
        windDirectionDeg: 0,
        windSpeedKts: 0,
        takeoff: cd,
        enrouteObstacle: cd,
        enrouteObstacleAntiIce: cd,
        enroute: cd,
        enrouteAntiIce: cd
      )
    }
    return ClimbProfile(dataPoints: dataPoints, seaLevelPressureInHg: 29.92)
  }

  // MARK: - Missing figures

  @Test
  func `the first altitude with no gradient says which kind of no-answer it was`() throws {
    // The charts run out above 5,000 ft.
    let offscale = makeProfile([
      (altitudeFt: 0, gradient: .value(400)),
      (altitudeFt: 5000, gradient: .value(300)),
      (altitudeFt: 10000, gradient: .offscaleHigh(clamped: nil))
    ])
    let gap = try #require(offscale.firstGradientGap(from: 0, to: 10000, profile: defaultProfile))
    #expect(gap.reason == .offscaleHigh(clamped: nil))
    // Reported where the reading actually stops — the first step past the last altitude the
    // model can answer for — rather than the data point that refused.
    #expect(gap.altitudeFt > 5000)
    #expect(gap.altitudeFt <= 5050)

    // A hole in the tables is a different answer at the same altitude.
    let hole = makeProfile([
      (altitudeFt: 0, gradient: .value(400)),
      (altitudeFt: 5000, gradient: .value(300)),
      (altitudeFt: 10000, gradient: .notAvailable)
    ])
    let holeGap = try #require(hole.firstGradientGap(from: 0, to: 10000, profile: defaultProfile))
    #expect(holeGap.reason == .notAvailable)
  }

  @Test
  func `every band with no gradient is reported, wherever the charts resume`() throws {
    // A hole at 10,000 ft leaves 5,000–15,000 ft without a figure; the charts end above 20,000 ft.
    let profile = makeProfile([
      (altitudeFt: 0, gradient: .value(400)),
      (altitudeFt: 5000, gradient: .value(300)),
      (altitudeFt: 10000, gradient: .notAvailable),
      (altitudeFt: 15000, gradient: .value(250)),
      (altitudeFt: 20000, gradient: .value(200)),
      (altitudeFt: 25000, gradient: .offscaleHigh(clamped: nil))
    ])

    let bands = profile.bandsWithoutGradient(from: 0, to: 25000, profile: defaultProfile)
    try #require(bands.count == 2)
    #expect((5000...5050).contains(bands[0].lowerBound))
    #expect((15000...15050).contains(bands[0].upperBound))
    #expect((20000...20050).contains(bands[1].lowerBound))
    #expect(bands[1].upperBound == 25000)
  }

  @Test
  func `a profile that answers throughout reports no gap`() {
    let profile = makeVaryingProfile([
      (altitudeFt: 0, gradientFtPerNM: 400),
      (altitudeFt: 5000, gradientFtPerNM: 300),
      (altitudeFt: 10000, gradientFtPerNM: 200)
    ])

    #expect(profile.firstGradientGap(from: 0, to: 10000, profile: defaultProfile) == nil)
  }

  @Test
  func `an altitude the model could not answer for reports rather than trapping`() {
    // The charts run out above 10,000 ft, so that point carries a refusal instead of a gradient.
    let profile = makeProfile([
      (altitudeFt: 0, gradient: .value(400)),
      (altitudeFt: 5000, gradient: .value(300)),
      (altitudeFt: 10000, gradient: .offscaleHigh(clamped: nil))
    ])

    // Below the missing point the profile still answers.
    #expect(profile.gradient(at: 2500, profile: defaultProfile) == 350)

    // Reading towards it does not interpolate half way to a number that was never there, and the
    // integrators report the gap instead of reading through it.
    #expect(profile.gradient(at: 7500, profile: defaultProfile) == nil)
    #expect(profile.altitude(after: 30, from: 0, profile: defaultProfile) == nil)
    #expect(profile.distance(from: 0, to: 9000, profile: defaultProfile) == nil)
  }

  @Test
  func `which answer the model lacked survives to the data point`() {
    // The distinction the bare gradient cannot carry is still on the profile itself: a hole in
    // the tables reads differently to conditions off the end of them.
    let profile = makeProfile([
      (altitudeFt: 0, gradient: .notAvailable),
      (altitudeFt: 5000, gradient: .offscaleHigh(clamped: nil))
    ])

    #expect(profile.dataPoints[0].climbData(for: defaultProfile).gradientFtPerNM == .notAvailable)
    #expect(
      profile.dataPoints[1].climbData(for: defaultProfile).gradientFtPerNM
        == .offscaleHigh(clamped: nil)
    )
  }

  @Test
  func `a figure held at the edge of the charts is climbed on`() throws {
    let profile = makeProfile([
      (altitudeFt: 0, gradient: .offscaleLow(clamped: 400)),
      (altitudeFt: 5000, gradient: .offscaleLow(clamped: 300))
    ])

    #expect(profile.gradient(at: 2500, profile: defaultProfile) == 350)
    #expect(profile.firstGradientGap(from: 0, to: 5000, profile: defaultProfile) == nil)
    #expect(profile.distance(from: 0, to: 5000, profile: defaultProfile) != nil)
  }

  // MARK: - gradient(at:profile:)

  @Test
  func `gradient at exact data point`() throws {
    let profile = makeVaryingProfile([
      (altitudeFt: 0, gradientFtPerNM: 400),
      (altitudeFt: 5000, gradientFtPerNM: 300),
      (altitudeFt: 10000, gradientFtPerNM: 200)
    ])
    let g = try #require(profile.gradient(at: 5000, profile: defaultProfile))
    #expect(g.isApproximatelyEqual(to: 300, absoluteTolerance: 0.001))
  }

  @Test
  func `gradient interpolates between points`() throws {
    let profile = makeVaryingProfile([
      (altitudeFt: 0, gradientFtPerNM: 400),
      (altitudeFt: 10000, gradientFtPerNM: 200)
    ])
    // Midpoint should be 300
    let g = try #require(profile.gradient(at: 5000, profile: defaultProfile))
    #expect(g.isApproximatelyEqual(to: 300, absoluteTolerance: 0.001))
  }

  @Test
  func `gradient clamps below range`() throws {
    let profile = makeVaryingProfile([
      (altitudeFt: 1000, gradientFtPerNM: 350),
      (altitudeFt: 10000, gradientFtPerNM: 200)
    ])
    let g = try #require(profile.gradient(at: 0, profile: defaultProfile))
    #expect(g.isApproximatelyEqual(to: 350, absoluteTolerance: 0.001))
  }

  @Test
  func `gradient clamps above range`() throws {
    let profile = makeVaryingProfile([
      (altitudeFt: 0, gradientFtPerNM: 400),
      (altitudeFt: 10000, gradientFtPerNM: 200)
    ])
    let g = try #require(profile.gradient(at: 15000, profile: defaultProfile))
    #expect(g.isApproximatelyEqual(to: 200, absoluteTolerance: 0.001))
  }

  @Test
  func `gradient empty data points`() {
    let profile = ClimbProfile(dataPoints: [], seaLevelPressureInHg: 29.92)
    #expect(profile.gradient(at: 5000, profile: defaultProfile) == nil)
  }

  @Test
  func `gradient single data point`() throws {
    let profile = makeVaryingProfile([
      (altitudeFt: 5000, gradientFtPerNM: 300)
    ])
    // Single data point: below range clamp
    let gLow = try #require(profile.gradient(at: 0, profile: defaultProfile))
    #expect(gLow.isApproximatelyEqual(to: 300, absoluteTolerance: 0.001))
    // Above range clamp
    let gHigh = try #require(profile.gradient(at: 10000, profile: defaultProfile))
    #expect(gHigh.isApproximatelyEqual(to: 300, absoluteTolerance: 0.001))
  }

  @Test
  func `init sorts data points`() {
    let profile = makeVaryingProfile([
      (altitudeFt: 10000, gradientFtPerNM: 200),
      (altitudeFt: 0, gradientFtPerNM: 400),
      (altitudeFt: 5000, gradientFtPerNM: 300)
    ])
    #expect(profile.dataPoints[0].altitudeFt == 0)
    #expect(profile.dataPoints[1].altitudeFt == 5000)
    #expect(profile.dataPoints[2].altitudeFt == 10000)
  }

  // MARK: - altitude(after:from:profile:)

  @Test
  func `altitude constant gradient`() throws {
    // 300 ft/NM constant; after 10 NM from 1000 ft => 1000 + 3000 = 4000
    let profile = Helper.createTestClimbProfile(gradientFtPerNM: 300)
    let alt = try #require(profile.altitude(after: 10, from: 1000, profile: defaultProfile))
    #expect(alt.isApproximatelyEqual(to: 4000, absoluteTolerance: 5))
  }

  @Test
  func `altitude varying gradient`() throws {
    // Gradient decreases with altitude: should gain less than linear extrapolation
    let profile = makeVaryingProfile([
      (altitudeFt: 0, gradientFtPerNM: 400),
      (altitudeFt: 10000, gradientFtPerNM: 100)
    ])
    let alt = try #require(profile.altitude(after: 10, from: 0, profile: defaultProfile))
    // Linear at 400 ft/NM would give 4000; with decreasing gradient should be less
    #expect(alt < 4000)
    #expect(alt > 1000)
  }

  @Test
  func `altitude zero distance`() throws {
    let profile = Helper.createTestClimbProfile()
    let alt = try #require(profile.altitude(after: 0, from: 5000, profile: defaultProfile))
    #expect(alt.isApproximatelyEqual(to: 5000, absoluteTolerance: 0.001))
  }

  @Test
  func `altitude negative distance`() {
    let profile = Helper.createTestClimbProfile()
    #expect(profile.altitude(after: -1, from: 5000, profile: defaultProfile) == nil)
  }

  @Test
  func `altitude empty profile`() {
    let profile = ClimbProfile(dataPoints: [], seaLevelPressureInHg: 29.92)
    #expect(profile.altitude(after: 10, from: 5000, profile: defaultProfile) == nil)
  }

  // MARK: - distance(from:to:profile:)

  @Test
  func `distance constant gradient`() throws {
    // 300 ft/NM; climbing 3000 ft requires 10 NM
    let profile = Helper.createTestClimbProfile(gradientFtPerNM: 300)
    let dist = try #require(profile.distance(from: 1000, to: 4000, profile: defaultProfile))
    #expect(dist.isApproximatelyEqual(to: 10, absoluteTolerance: 0.5))
  }

  @Test
  func `distance start equals end`() {
    let profile = Helper.createTestClimbProfile()
    #expect(profile.distance(from: 5000, to: 5000, profile: defaultProfile) == nil)
  }

  @Test
  func `distance start above end`() {
    let profile = Helper.createTestClimbProfile()
    #expect(profile.distance(from: 5000, to: 3000, profile: defaultProfile) == nil)
  }

  @Test
  func `distance through an altitude the aircraft cannot climb is nil`() {
    let profile = makeVaryingProfile([(0, 300), (5000, 0), (10000, -100)])
    #expect(profile.distance(from: 1000, to: 8000, profile: defaultProfile) == nil)
  }

  @Test
  func `distance round trips with altitude`() throws {
    let profile = Helper.createTestClimbProfile(gradientFtPerNM: 300)
    let startAlt = 2000.0
    let endAlt = 5000.0
    let dist = try #require(profile.distance(from: startAlt, to: endAlt, profile: defaultProfile))
    let recoveredAlt = try #require(
      profile.altitude(after: dist, from: startAlt, profile: defaultProfile)
    )
    #expect(recoveredAlt.isApproximatelyEqual(to: endAlt, absoluteTolerance: 10))
  }

  // MARK: - TAS computation

  @Test
  func `true airspeed at sea level ISA`() throws {
    // At sea level ISA (15C, 29.92 inHg), TAS ~= IAS
    let profile = makeProfile(gradientFtPerNM: 300, altitudes: [0])
    let tas = try #require(profile.trueAirspeed(at: 0, profile: defaultProfile))
    // Should be very close to 170 KIAS at sea level standard conditions
    #expect(tas.isApproximatelyEqual(to: 170, absoluteTolerance: 2))
  }

  @Test
  func `true airspeed increases with altitude`() throws {
    // TAS should be greater than IAS at altitude (lower density)
    let profile = makeProfile(gradientFtPerNM: 300, altitudes: [0, 10000])
    let tasLow = try #require(profile.trueAirspeed(at: 0, profile: defaultProfile))
    let tasHigh = try #require(profile.trueAirspeed(at: 10000, profile: defaultProfile))
    #expect(tasHigh > tasLow)
    // At 10,000 ft ISA, TAS should be roughly 15-20% more than IAS
    #expect(tasHigh > 170 * 1.10)
    #expect(tasHigh < 170 * 1.30)
  }

  @Test
  func `true airspeed interpolation`() throws {
    // TAS at midpoint should be between endpoints
    let profile = makeProfile(gradientFtPerNM: 300, altitudes: [0, 10000])
    let tasLow = try #require(profile.trueAirspeed(at: 0, profile: defaultProfile))
    let tasMid = try #require(profile.trueAirspeed(at: 5000, profile: defaultProfile))
    let tasHigh = try #require(profile.trueAirspeed(at: 10000, profile: defaultProfile))
    #expect(tasMid > tasLow)
    #expect(tasMid < tasHigh)
  }

  // MARK: - Wind interpolation

  @Test
  func `wind direction interpolation`() throws {
    let cd = uniformClimbData(gradientFtPerNM: 300)
    let dp1 = ClimbProfile.DataPoint(
      altitudeFt: 0,
      outsideAirTemperatureC: 15,
      windDirectionDeg: 180,
      windSpeedKts: 10,
      takeoff: cd,
      enrouteObstacle: cd,
      enrouteObstacleAntiIce: cd,
      enroute: cd,
      enrouteAntiIce: cd
    )
    let dp2 = ClimbProfile.DataPoint(
      altitudeFt: 10000,
      outsideAirTemperatureC: 5,
      windDirectionDeg: 270,
      windSpeedKts: 30,
      takeoff: cd,
      enrouteObstacle: cd,
      enrouteObstacleAntiIce: cd,
      enroute: cd,
      enrouteAntiIce: cd
    )
    let profile = ClimbProfile(dataPoints: [dp1, dp2], seaLevelPressureInHg: 29.92)

    let dir = try #require(profile.windDirection(at: 5000))
    #expect(dir.isApproximatelyEqual(to: 225, absoluteTolerance: 0.1))

    let spd = try #require(profile.windSpeed(at: 5000))
    #expect(spd.isApproximatelyEqual(to: 20, absoluteTolerance: 0.1))
  }

  @Test
  func `wind speed clamps outside range`() throws {
    let cd = uniformClimbData(gradientFtPerNM: 300)
    let dp = ClimbProfile.DataPoint(
      altitudeFt: 5000,
      outsideAirTemperatureC: 5,
      windDirectionDeg: 270,
      windSpeedKts: 25,
      takeoff: cd,
      enrouteObstacle: cd,
      enrouteObstacleAntiIce: cd,
      enroute: cd,
      enrouteAntiIce: cd
    )
    let profile = ClimbProfile(dataPoints: [dp], seaLevelPressureInHg: 29.92)

    let spdBelow = try #require(profile.windSpeed(at: 0))
    #expect(spdBelow.isApproximatelyEqual(to: 25, absoluteTolerance: 0.1))

    let spdAbove = try #require(profile.windSpeed(at: 10000))
    #expect(spdAbove.isApproximatelyEqual(to: 25, absoluteTolerance: 0.1))
  }

  // MARK: - Profile type selection

  @Test
  func `different profile types return different gradients`() throws {
    // Create a profile where takeoff and enroute have different gradients
    let altitudes: [Double] = [0, 5000, 10000]
    let dataPoints = altitudes.map { alt in
      ClimbProfile.DataPoint(
        altitudeFt: alt,
        outsideAirTemperatureC: 15.0 - alt * 0.00198,
        windDirectionDeg: 0,
        windSpeedKts: 0,
        takeoff: .init(gradientFtPerNM: .value(500), indicatedAirspeedKts: .value(91)),
        enrouteObstacle: .init(gradientFtPerNM: .value(400), indicatedAirspeedKts: .value(120)),
        enrouteObstacleAntiIce: .init(
          gradientFtPerNM: .value(350),
          indicatedAirspeedKts: .value(120)
        ),
        enroute: .init(gradientFtPerNM: .value(300), indicatedAirspeedKts: .value(170)),
        enrouteAntiIce: .init(gradientFtPerNM: .value(250), indicatedAirspeedKts: .value(160))
      )
    }
    let profile = ClimbProfile(dataPoints: dataPoints, seaLevelPressureInHg: 29.92)

    let takeoffGrad = try #require(profile.gradient(at: 5000, profile: .takeoff))
    let obstacleGrad = try #require(
      profile.gradient(at: 5000, profile: .enrouteObstacle(antiIce: false))
    )
    let obstacleIceGrad = try #require(
      profile.gradient(at: 5000, profile: .enrouteObstacle(antiIce: true))
    )
    let enrouteGrad = try #require(profile.gradient(at: 5000, profile: .enroute(antiIce: false)))
    let enrouteIceGrad = try #require(profile.gradient(at: 5000, profile: .enroute(antiIce: true)))

    #expect(takeoffGrad.isApproximatelyEqual(to: 500, absoluteTolerance: 0.001))
    #expect(obstacleGrad.isApproximatelyEqual(to: 400, absoluteTolerance: 0.001))
    #expect(obstacleIceGrad.isApproximatelyEqual(to: 350, absoluteTolerance: 0.001))
    #expect(enrouteGrad.isApproximatelyEqual(to: 300, absoluteTolerance: 0.001))
    #expect(enrouteIceGrad.isApproximatelyEqual(to: 250, absoluteTolerance: 0.001))
  }
}
