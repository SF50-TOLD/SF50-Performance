import Foundation

/// The decoded `manifest.json` of a format 2 data package: the fields a calculation reads.
///
/// The manifest's full schema is specified by Data-Extraction's `docs/data-package.md`. Fields a
/// calculation doesn't read, such as provenance and fits, are not decoded.
struct Manifest: Decodable {
  let format: Int
  let equationFormat: String
  let aircraft: Aircraft
  let documents: [String: Document]
  let configurations: [String: Configuration]
  let variations: [String: Variation]
  let tables: [String: Table]
  let modifiers: [Modifier]
  let combinations: [Combination]
  let interpolations: [Interpolation]?
  let solutions: [Solution]?
  let standardTemperature: StandardTemperature?
  let limits: [Limit]

  enum CodingKeys: String, CodingKey {
    case format, aircraft, documents, configurations, variations, tables, modifiers, combinations,
      interpolations, solutions, limits
    case equationFormat = "equation_format"
    case standardTemperature = "standard_temperature"
  }

  struct Aircraft: Decodable {
    let name: String
    let title: String
  }

  struct Document: Decodable, Sendable {
    let title: String
    let kind: String
    let status: String
  }

  struct Configuration: Decodable {
    let base: String
    let supplements: [String]
    let tables: [String: String]

    /// Positions in the manifest's `limits`.
    let limits: [Int]
  }

  struct Variation: Decodable {
    let kind: String
    let baseline: String?
    let description: String
    let values: [String: Value]

    struct Value: Decodable {
      let label: String
      let implies: [String: String]
      let unsupported: String?
      let unextracted: String?
    }
  }

  struct Table: Decodable {
    let identity: String
    let quantity: String
    let unit: String
    let inputs: [Input]
    let conditions: [String: String]
    let `where`: [Test]
    let datum: String?
    let status: String
    let equation: String?
    let hold: [String: String]
    let unbounded: [String: String]?
    let extrapolation: [String: [Double?]]?
    let checks: [Check]

    struct Input: Decodable {
      let name: String
      let unit: String
      let values: [String]?
    }
  }

  struct Modifier: Decodable {
    let name: String
    let target: String
    let operation: String
    let value: Scalar
    let driver: Driver?
    let basis: Basis?
    let stage: Int
    let when: [String: String]
    let `where`: [Test]
    let produces: String?
    let reference: String
    let status: String
    let documents: [String]
    let withDocuments: [String]?

    enum CodingKeys: String, CodingKey {
      case name, target, operation, value, driver, basis, stage, when, `where`, produces, reference,
        status, documents
      case withDocuments = "with_documents"
    }

    struct Driver: Decodable {
      let variable: String
      let per: Double?
      let pivot: Double
      let side: String
      let clamp: [Double?]
      let rounding: String
      let limits: [Double?]
      let unit: String?
      let roundShare: RoundShare?
      let cumulative: Bool?

      enum CodingKeys: String, CodingKey {
        case variable, per, pivot, side, clamp, rounding, limits, unit, cumulative
        case roundShare = "round_share"
      }

      struct RoundShare: Decodable {
        let step: Double
        let mode: String
      }
    }

    struct Basis: Decodable {
      let table: String
      let afterStage: Int?
      let pinned: [String: Double]

      enum CodingKeys: String, CodingKey {
        case table, pinned
        case afterStage = "after_stage"
      }
    }
  }

  struct Combination: Decodable {
    let name: String
    let produces: String
    let of: [String]
    let rule: String
    let coefficient: Double?
    let status: String
    let under: [String: String]?
    let when: [String: String]?
    let documents: [String]?
    let `where`: [Test]?
  }

  struct Interpolation: Decodable {
    let name: String
    let identity: String
    let variable: String
    let between: [Double]
    let when: [String: String]
    let status: String
    let documents: [String]?
    let endsBeyondLimits: Bool?

    enum CodingKeys: String, CodingKey {
      case name, identity, variable, between, when, status, documents
      case endsBeyondLimits = "ends_beyond_limits"
    }
  }

  struct Solution: Decodable {
    let name: String
    let produces: String
    let identity: String
    let variable: String
    let target: Scalar
    let between: [Double]
    let when: [String: String]
    let status: String
  }

  struct Limit: Decodable {
    let name: String
    let value: Scalar
    let unit: String
    let sources: [String]
    let conditions: [String: String]?
    let bounds: String?
    let side: String?
    let identities: [String]?
    let `where`: [Test]?
    let requires: [String]?
    let excludes: [String]?
    let ifGiven: Bool?

    enum CodingKeys: String, CodingKey {
      case name, value, unit, sources, conditions, bounds, side, identities, `where`, requires,
        excludes
      case ifGiven = "if_given"
    }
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

  /// One entry of a `where`: a numeric test, an any-of group, or, within a group, a selected value.
  indirect enum Test: Decodable, Sendable {
    case predicate(variable: String, operator: String, value: Double)
    case anyOf([Self])
    case selected(axis: String, value: String)

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      if let terms = try container.decodeIfPresent([Self].self, forKey: .anyOf) {
        self = .anyOf(terms)
      } else if let axis = try container.decodeIfPresent(String.self, forKey: .axis) {
        self = .selected(axis: axis, value: try container.decode(String.self, forKey: .value))
      } else {
        self = .predicate(
          variable: try container.decode(String.self, forKey: .variable),
          operator: try container.decode(String.self, forKey: .operator),
          value: try container.decode(Double.self, forKey: .value)
        )
      }
    }

    private enum CodingKeys: String, CodingKey {
      case variable, `operator`, value, axis
      case anyOf = "any_of"
    }
  }

  /// A check a table declares about itself.
  enum Check: Decodable {
    case workedExample(WorkedExample)
    case ordering(Ordering)
    case grid(Grid)
    case printed(Printed)
    case unknown(String)

    init(from decoder: any Decoder) throws {
      let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)
      switch type {
        case "worked-example": self = .workedExample(try WorkedExample(from: decoder))
        case "ordering": self = .ordering(try Ordering(from: decoder))
        case "grid": self = .grid(try Grid(from: decoder))
        case "printed": self = .printed(try Printed(from: decoder))
        default: self = .unknown(type)
      }
    }

    private enum CodingKeys: String, CodingKey { case type }

    struct WorkedExample: Decodable {
      let inputs: [String: Double]
      let conditions: [String: String]
      let expected: [String: Double]
      let tolerance: Double
      let mode: String
      let source: String
      let modifiers: Bool
      let start: [String: Double]?
      let given: [String: Double]?
      let unreproduced: String?
      let unpublished: String?
      let refusedWith: [String]?
      let embodied: [String]?

      enum CodingKeys: String, CodingKey {
        case inputs, conditions, expected, tolerance, mode, source, modifiers, start, given,
          unreproduced, unpublished, embodied
        case refusedWith = "refused_with"
      }
    }

    struct Ordering: Decodable {
      let lower: String
      let upper: String
      let over: [String: [Double]]?
      let conditions: [String: String]?
      let embodied: [String]?
    }

    struct Grid: Decodable {
      let axes: [String: [Double]]?
      let complete: Bool
      let cells: [[String: Double]]?
    }

    struct Printed: Decodable {
      let tables: [String]
    }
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
