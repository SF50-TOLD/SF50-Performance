public import Foundation

/// A data package can't be found or read.
///
/// The library holds no data, so this is an error in the packages an ``AircraftCatalog`` was given:
/// one is missing, damaged, or in a format this version of the library doesn't read.
public enum PerformanceDataError: Error, LocalizedError {
  /// A file of a data package doesn't exist.
  case missingResource(path: String)

  /// A file or directory of data exists but couldn't be read.
  case unreadableResource(path: String, underlying: any Error)

  /// A data package is in a format, or holds equations in one, that the library doesn't read.
  case unsupportedPackageFormat(package: String, format: String)

  /// A data package uses features the library doesn't implement.
  case unsupportedPackageFeatures(package: String, features: [String])

  /// No source holds a package for the aircraft type.
  case notBundled(aircraft: String, available: [String])

  /// Two places hold a package for one aircraft type.
  case duplicatePackage(aircraft: String, locations: [String])

  /// That data couldn't be loaded.
  public var errorDescription: String? {
    String(
      localized: "Performance data couldn’t be loaded.",
      bundle: .module,
      comment: "Error description for missing or damaged bundled performance data."
    )
  }

  /// What is wrong, and with which package or file.
  public var failureReason: String? {
    switch self {
      case .missingResource(let path):
        String(
          localized: "The data file “\(path)” is missing.",
          bundle: .module,
          comment: "Failure reason for bundled performance data. The argument is a file path."
        )
      case let .unreadableResource(path, underlying):
        String(
          localized: "The data file “\(path)” couldn’t be read: \(underlying.localizedDescription)",
          bundle: .module,
          comment:
            "Failure reason for bundled performance data. The arguments are a file path and the underlying error."
        )
      case let .unsupportedPackageFormat(package, format):
        String(
          localized: "The “\(package)” data is in an unsupported format (\(format)).",
          bundle: .module,
          comment:
            "Failure reason for bundled performance data. The arguments are a data package name and its format."
        )
      case let .unsupportedPackageFeatures(package, features):
        String(
          localized:
            "The “\(package)” data uses unsupported features (\(features.joined(separator: ", "))).",
          bundle: .module,
          comment:
            "Failure reason for bundled performance data. The arguments are a data package name and a list of feature identifiers."
        )
      case let .notBundled(aircraft, available):
        String(
          localized:
            "There’s no data for “\(aircraft)”. There is data for: \(available.joined(separator: ", ")).",
          bundle: .module,
          comment:
            "Failure reason for performance data. The arguments are an aircraft type identifier and a list of those that have data."
        )
      case let .duplicatePackage(aircraft, locations):
        String(
          localized:
            "The data for “\(aircraft)” is in more than one place: \(locations.joined(separator: ", ")).",
          bundle: .module,
          comment:
            "Failure reason for performance data. The arguments are an aircraft type identifier and a list of directory paths."
        )
    }
  }
}
