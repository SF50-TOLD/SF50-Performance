import Foundation
import Testing

@testable import AircraftPerformance

/// The reader's results against golden vectors from Data-Extraction's reference evaluator, written by
/// `script/golden-vectors`.
///
/// The vectors are read from the file `GOLDEN_VECTORS` names, and the packages from
/// ``PackageDirectory``. The suite is disabled without both, since vectors derived from manual
/// extracts never live in this repository.
@Suite(
  "Golden vectors",
  .enabled(if: GoldenVectors.url != nil && PackageDirectory.data != nil)
)
struct GoldenVectorTests {
  private static let relativeTolerance = 1e-9

  private static func mismatch(_ vector: GoldenVectors.Vector, package: PerformancePackage)
    -> String?
  {
    let outcome: Result<Double, Refusal>
    do {
      outcome = .success(
        try package.evaluate(
          vector.identity,
          inputs: vector.inputs,
          choices: vector.choices,
          configuration: vector.configuration,
          mode: vector.mode == "grid" ? .grid : .interpolate
        )
      )
    } catch {
      outcome = .failure(error)
    }
    switch (outcome, vector.value, vector.refusal) {
      case let (.success(value), expected?, _):
        let tolerance = relativeTolerance * max(abs(value), abs(expected), 1)
        return value == expected || abs(value - expected) <= tolerance
          ? nil : "\(vector): \(value), expected \(expected)"
      case let (.failure(refusal), _, expected?):
        return refusalClass(refusal) == expected ? nil : "\(vector): refused \(refusal.message)"
      case let (.success(value), nil, expected):
        return "\(vector): \(value), expected refusal \(expected ?? "")"
      case let (.failure(refusal), expected, _):
        return "\(vector): refused \(refusal.message), expected \(expected.map { "\($0)" } ?? "")"
    }
  }

  private static func refusalClass(_ refusal: Refusal) -> String {
    if case .limit = refusal.kind { return "limit" }
    if refusal.isWantOfData { return "want-of-data" }
    if refusal.isSelection { return "selection" }
    return "invalid"
  }

  @Test("Every vector matches the reference evaluator")
  func vectors() throws {
    let vectors = try GoldenVectors.load()
    let directory = try #require(PackageDirectory.data)
    var packages = [String: PerformancePackage]()
    var mismatches = [String]()
    for vector in vectors {
      let package =
        try packages[vector.aircraft]
        ?? PerformancePackage(directory: directory.appending(path: vector.aircraft))
      packages[vector.aircraft] = package
      if let mismatch = Self.mismatch(vector, package: package) { mismatches.append(mismatch) }
    }
    #expect(
      mismatches.isEmpty,
      "\(mismatches.count) of \(vectors.count) vectors differ:\n\(mismatches.prefix(40).joined(separator: "\n"))"
    )
  }
}

/// Golden vectors written by `script/golden-vectors`.
enum GoldenVectors {
  static let url: URL? = ProcessInfo.processInfo.environment["GOLDEN_VECTORS"].map {
    URL(filePath: $0)
  }

  static func load() throws -> [Vector] {
    let url = try #require(url)
    let decoder = JSONDecoder()
    decoder.allowsJSON5 = true  // Python writes unbounded results as `Infinity`.
    return try decoder.decode([Vector].self, from: Data(contentsOf: url))
  }

  /// One calculation and the reference evaluator's result.
  struct Vector: Decodable, CustomStringConvertible {
    let aircraft: String
    let configuration: String
    let identity: String
    let choices: [String: String]
    let inputs: [String: Double]
    let mode: String
    let value: Double?
    let refusal: String?

    var description: String {
      let inputs = inputs.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
      let choices = choices.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
      return
        "\(aircraft)/\(configuration) \(identity) [\(choices.joined(separator: ", "))] (\(inputs.joined(separator: ", "))) \(mode)"
    }
  }
}
