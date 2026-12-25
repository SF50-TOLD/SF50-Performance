public import Foundation

/// What the airplane carries for a calculation.
public struct Loadout: Hashable, Sendable {
  /// The airplane's weight.
  public var weight: Measurement<UnitMass>

  /// The values chosen on the package's axes.
  public var choices: Choices

  /// The weight without fuel, for packages that read it.
  public var zeroFuelWeight: Measurement<UnitMass>?

  /// The fuel aboard, for packages that read it.
  public var fuel: FuelQuantity?

  /// Any other input by variable, such as `cg` or a package's own.
  public var additionalInputs: Inputs

  /// Weight, zero-fuel weight and fuel, then ``additionalInputs``, which win.
  public var inputs: Inputs {
    var inputs = Inputs()
    inputs.set(.weight, weight)
    if let zeroFuelWeight { inputs.set(.zeroFuelWeight, zeroFuelWeight) }
    switch fuel {
      case .volume(let volume): inputs.set(.fuel, volume)
      case .mass(let mass): inputs.set(.fuel, mass)
      case nil: break
    }
    return inputs.merging(additionalInputs)
  }

  /// The weight figures are computed for, which is the one among ``additionalInputs`` where there
  /// is one.
  var computedWeight: Measurement<UnitMass> {
    guard case .measurement(let given) = additionalInputs[.weight],
      let unit = given.unit as? UnitMass
    else { return weight }
    return Measurement(value: given.value, unit: unit)
  }

  /// A loadout of a weight and what else is known.
  public init(
    weight: Measurement<UnitMass>,
    choices: Choices = [:],
    zeroFuelWeight: Measurement<UnitMass>? = nil,
    fuel: FuelQuantity? = nil,
    additionalInputs: Inputs = Inputs()
  ) {
    self.weight = weight
    self.choices = choices
    self.zeroFuelWeight = zeroFuelWeight
    self.fuel = fuel
    self.additionalInputs = additionalInputs
  }
}

/// Fuel aboard, as a volume or a mass, whichever the package reads.
public enum FuelQuantity: Hashable, Sendable {
  /// By volume.
  case volume(Measurement<UnitVolume>)

  /// By mass.
  case mass(Measurement<UnitMass>)
}
