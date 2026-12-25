import Testing

@testable import AircraftPerformance

@Suite
struct `Fixture packages` {
  @Test(arguments: Fixtures.aircraft)
  func `pass the checks they declare`(aircraft: String) throws {
    let verifier = try PackageVerifier(directory: Fixtures.directory(aircraft))
    let failures =
      verifier.failures() + verifier.understatedEquations() + verifier.extrapolations().failures
      + verifier.misreadBounds()
    #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
  }

  @Test(arguments: Fixtures.aircraft)
  func `settle on defaults or ask for a named choice`(aircraft: String) throws {
    let package = try Fixtures.package(aircraft)
    let failures = try package.configurations.flatMap { configuration in
      let airplane = try Aircraft(package: package, configuration: configuration.id)
      return Phase.allCases
        .filter { !airplane.principalIdentities(of: $0).isEmpty }
        .flatMap { DefaultSweep(airplane: airplane, phase: $0).failures() }
    }
    #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
  }
}
