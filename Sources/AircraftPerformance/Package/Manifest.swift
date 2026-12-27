import Foundation

/// The decoded `manifest.json` of a format 3 data package.
///
/// The manifest's full schema is specified by Data-Extraction's `docs/data-package.md`. Fields no
/// consumer of a calculation reads, such as provenance and fits, are not decoded.
struct Manifest: Decodable {
  let format: Int
  let features: [String]
  let equationFormat: String
  let aircraft: Aircraft
  let documents: [String: Document]
  let modifications: [String: Modification]?
  let configurations: [String: Configuration]
  let variations: [String: Variation]
  let variables: [String: Variable]
  let tables: [String: Table]
  let modifiers: [Modifier]
  let combinations: [Combination]
  let interpolations: [Interpolation]?
  let solutions: [Solution]?
  let composites: [Composite]?
  let standardTemperature: StandardTemperature?
  let extrapolationUncertainty: ExtrapolationUncertainty?
  let limits: [Limit]
  let refusals: [Refusal]
  let notes: [Note]

  enum CodingKeys: String, CodingKey {
    case format, features, aircraft, documents, modifications, configurations, variations,
      variables, tables, modifiers, combinations, interpolations, solutions, composites, limits,
      refusals, notes
    case equationFormat = "equation_format"
    case standardTemperature = "standard_temperature"
    case extrapolationUncertainty = "extrapolation_uncertainty"
  }

  /// A manifest's format alone, which says whether a reader can read the rest.
  struct Header: Decodable {
    /// The format as the manifest gives it, a number or a string.
    let format: String

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      if let number = try? container.decode(Double.self, forKey: .format) {
        format = number.formatted
      } else {
        format = try container.decode(String.self, forKey: .format)
      }
    }

    enum CodingKeys: CodingKey {
      case format
    }
  }

  /// The features a manifest of a supported format uses, read before the declarations they shape.
  struct FeatureList: Decodable {
    let features: [String]
  }

  /// What a manifest says it is, read without its declarations.
  struct Summary: Decodable {
    let format: Int
    let features: [String]
    let aircraft: Aircraft
    let configurations: [String: Unread]

    /// An object none of whose fields are read.
    struct Unread: Decodable {}
  }

  struct Aircraft: Decodable {
    let name: String
    let title: String
  }

  struct Note: Decodable {
    let subject: String
    let text: String?
    let sources: [String]
    let conditions: [String: String]
    let identities: [String]?
    let unapplied: Bool?
  }

  struct StandardTemperature: Decodable {
    let seaLevel: Double
    let gradient: Double
    let per: Double
    let unit: String
    let altitudeUnit: String

    enum CodingKeys: String, CodingKey {
      case gradient, per, unit
      case seaLevel = "sea_level"
      case altitudeUnit = "altitude_unit"
    }
  }

  /// How the error of the package's equations grows beyond their tables.
  struct ExtrapolationUncertainty: Decodable {
    /// The power of the distance beyond a table that the error grows with.
    let exponent: Double
  }

  /// A JSON value that is either a number or a string naming an identity.
  enum Scalar: Decodable, Sendable {
    case number(Double)
    case identity(String)

    init(from decoder: any Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let number = try? container.decode(Double.self) {
        self = .number(number)
      } else {
        self = .identity(try container.decode(String.self))
      }
    }
  }
}
