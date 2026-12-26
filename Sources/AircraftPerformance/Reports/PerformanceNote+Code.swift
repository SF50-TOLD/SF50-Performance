extension PerformanceNote {
  /// The codes, in the order notes are listed in.
  enum Code: String, CaseIterable {
    case choiceRequired = "choice_required"
    case missingInput = "missing_input"
    case noFigureInWind = "no_figure_in_wind"
    case noLengthForCondition = "no_length_for_condition"
    case stillAirLength = "still_air_length"
    case levelRunwayLength = "level_runway_length"
    case noClimb = "no_climb"
    case noFigure = "no_figure"
    case offscaleHigh = "offscale_high"
    case offscaleLow = "offscale_low"
    case runwayConditionNotApplied = "runway_condition_not_applied"
    case runwayConditionShorterThanDry = "runway_condition_shorter_than_dry"
    case runwayConditionUnchanged = "runway_condition_unchanged"
    case runwayConditionLengthSubstituted = "runway_condition_length_substituted"
    case runwayConditionNotShown = "runway_condition_not_shown"
    case assumedDepth = "assumed_depth"
    case assumedRunwayValue = "assumed_runway_value"
    case inputHeld = "input_held"
    case computedValueHeld = "computed_value_held"
    case correctionBeyondData = "correction_beyond_data"
    case dataNotApproved = "data_not_approved"
    case valueIsBound = "value_is_bound"
    case configurationNote = "configuration_note"
    case limitExceeded = "limit_exceeded"
    case crosswindExceedsLimit = "crosswind_exceeds_limit"
    case crosswindExceedsDemonstrated = "crosswind_exceeds_demonstrated"
    case tailwindExceedsLimit = "tailwind_exceeds_limit"
    case weightAboveMaximum = "weight_above_maximum"
    case zeroFuelWeightAboveMaximum = "zero_fuel_weight_above_maximum"
    case fuelExceedsCapacity = "fuel_exceeds_capacity"
    case elevationOutsideLimits = "elevation_outside_limits"
    case temperatureOutsideLimits = "temperature_outside_limits"
    case limitNotChecked = "limit_not_checked"
    case takeoffRunExceedsAvailable = "takeoff_run_exceeds_available"
    case takeoffDistanceExceedsAvailable = "takeoff_distance_exceeds_available"
    case takeoffFieldLengthExceedsAvailable = "takeoff_field_length_exceeds_available"
    case accelerateStopExceedsAvailable = "accelerate_stop_exceeds_available"
    case landingDistanceExceedsAvailable = "landing_distance_exceeds_available"
    case landingRunExceedsAvailable = "landing_run_exceeds_available"
    case landingFieldLengthExceedsAvailable = "landing_field_length_exceeds_available"
    case weightAboveLimitWeight = "weight_above_limit_weight"
    case runwayNotChecked = "runway_not_checked"
    case obstacleWithinTakeoffDistance = "obstacle_within_takeoff_distance"
    case insufficientClimbGradient = "insufficient_climb_gradient"
    case doesNotMeetGoAroundGradient = "does_not_meet_go_around_gradient"
    case VREFAdditiveNotApplied = "vref_additive_not_applied"
    case VREFAdditiveApproximate = "vref_additive_approximate"
    case rwyCCSafetyFactorNotApplied = "rwycc_safety_factor_not_applied"
    case gradientFromRate = "gradient_from_rate"
    case pressureAltitudeFromFieldElevation = "pressure_altitude_from_field_elevation"
    case standardTemperatureAssumed = "standard_temperature_assumed"
    case levelRunwayAssumed = "level_runway_assumed"
    case steadyWindAssumed = "steady_wind_assumed"
    case undirectedWind = "undirected_wind"
    case screenHeightAssumed = "screen_height_assumed"
    case stillAirAssumed = "still_air_assumed"
    case choiceNotUsed = "choice_not_used"
    case inputNotUsed = "input_not_used"
    case choiceOpen = "choice_open"

    var rank: Int { Self.allCases.firstIndex(of: self) ?? Self.allCases.count }

    init(of assumption: Assumption) {
      self =
        switch assumption {
          case .pressureAltitudeFromFieldElevation: .pressureAltitudeFromFieldElevation
          case .standardTemperature: .standardTemperatureAssumed
          case .levelRunway: .levelRunwayAssumed
          case .steadyWind: .steadyWindAssumed
          case .undirectedWind: .undirectedWind
          case .stillAir: .stillAirAssumed
        }
    }

    /// The code of a length longer than the runway offers.
    init(exceeded length: ComparedLength) {
      self =
        switch length {
          case .takeoffRun: .takeoffRunExceedsAvailable
          case .takeoffDistance: .takeoffDistanceExceedsAvailable
          case .takeoffFieldLength: .takeoffFieldLengthExceedsAvailable
          case .accelerateStopDistance: .accelerateStopExceedsAvailable
          case .landingDistance: .landingDistanceExceedsAvailable
          case .landingRun: .landingRunExceedsAvailable
          case .landingFieldLength: .landingFieldLengthExceedsAvailable
        }
    }

    /// A limit on a quantity most readouts name keeps its own code, where the limit bounds it from
    /// that side.
    init(of exceedance: LimitExceedance) {
      guard case .value(_, _, _, let side, _) = exceedance.excess else {
        self = .limitExceeded
        return
      }
      self =
        switch (Variable(rawValue: exceedance.variable), side) {
          case (.crosswind, .maximum): .crosswindExceedsLimit
          case (.tailwind, .maximum): .tailwindExceedsLimit
          case (.weight, .maximum): .weightAboveMaximum
          case (.zeroFuelWeight, .maximum): .zeroFuelWeightAboveMaximum
          case (.fuel, .maximum): .fuelExceedsCapacity
          case (.airportElevation, _), (.altitude, _): .elevationOutsideLimits
          case (.temperature, _), (.isaDeviation, _): .temperatureOutsideLimits
          default: .limitExceeded
        }
    }
  }
}
