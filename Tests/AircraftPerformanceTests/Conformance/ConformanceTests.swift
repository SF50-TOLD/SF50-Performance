import Foundation
import Testing

/// Every check declared in a directory of format 2 packages, run through the reader.
///
/// The suite is disabled where no package directory exists, since manual extracts never live in this
/// repository.
@Suite("Package conformance", .enabled(if: PackageDirectory.data != nil))
struct ConformanceTests {
  static let aircraft = PackageDirectory.aircraft

  @Test("The package directory holds packages", .enabled(if: PackageDirectory.isConfigured))
  func holdsPackages() {
    #expect(
      !Self.aircraft.isEmpty,
      "DATA_EXTRACTION_DIR holds no <aircraft>/manifest.json under its data directory"
    )
  }

  @Test("Every declared check passes", arguments: aircraft)
  func checks(aircraft: String) throws {
    let directory = try #require(PackageDirectory.data).appending(path: aircraft)
    let verifier = try PackageVerifier(directory: directory)
    let failures = verifier.failures()
    #expect(failures.isEmpty, "\(failures.count) failures:\n\(failures.joined(separator: "\n"))")
  }

  @Test("Every equation lies within its recorded error of its table", arguments: aircraft)
  func equationErrors(aircraft: String) throws {
    let directory = try #require(PackageDirectory.data).appending(path: aircraft)
    let failures = try PackageVerifier(directory: directory).understatedEquations()
    #expect(failures.isEmpty, "\(failures.count) failures:\n\(failures.joined(separator: "\n"))")
  }

  @Test("Equations extrapolate beyond their tables or refuse", arguments: aircraft)
  func extrapolations(aircraft: String) throws {
    let directory = try #require(PackageDirectory.data).appending(path: aircraft)
    let found = try PackageVerifier(directory: directory).extrapolations()
    if !found.notSwept.isEmpty {
      Issue.record(
        "\(found.notSwept.count) inputs print one value, so no read lies beyond them: \(found.notSwept.prefix(5))",
        severity: .warning
      )
    }
    #expect(
      found.failures.isEmpty,
      """
      \(found.failures.count) of \(found.values + found.guarded) reads, of which \(found.clamped) \
      were read short and \(found.guarded) refused; \(found.limited) more refused for a limit and \
      \(found.unpublished) unpublished:
      \(found.failures.prefix(40).joined(separator: "\n"))
      """
    )
  }
}

/// Where the format 2 packages are read from: the `data` directory of the Data-Extraction checkout
/// `DATA_EXTRACTION_DIR` names, or of the checkout beside this repository when it is unset.
enum PackageDirectory {
  /// Whether `DATA_EXTRACTION_DIR` is set, so that the suites run, and fail if it holds no packages,
  /// rather than fall back to another checkout.
  static let isConfigured = environmentRoot != nil

  static let data: URL? = {
    if let environmentRoot {
      return environmentRoot.appending(path: "data", directoryHint: .isDirectory)
    }
    let sibling = URL(filePath: #filePath)
      .deletingLastPathComponent()
      .appending(path: "../../../../Data-Extraction/data", directoryHint: .isDirectory)
      .standardized
    return packages(in: sibling).isEmpty ? nil : sibling
  }()

  static let aircraft: [String] = data.map(packages(in:)) ?? []

  private static let environmentRoot: URL? = ProcessInfo.processInfo
    .environment["DATA_EXTRACTION_DIR"].map { URL(filePath: $0, directoryHint: .isDirectory) }

  private static func packages(in directory: URL) -> [String] {
    let entries = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return
      entries
      .filter {
        FileManager.default.fileExists(
          atPath: directory.appending(path: "\($0)/manifest.json").path
        )
      }
      .sorted()
  }
}
