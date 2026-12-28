extension Manifest {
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
    let label: String

    /// Whether it corrects each end of a segment before they are differenced.
    let eachEnd: Bool?
    let reader: String?

    enum CodingKeys: String, CodingKey {
      case name, target, operation, value, driver, basis, stage, when, `where`, produces, reference,
        status, documents, label, reader
      case withDocuments = "with_documents"
      case eachEnd = "each_end"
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
    let label: String
    let unit: String?
    let withDocuments: [String]?
    let reader: String?

    enum CodingKeys: String, CodingKey {
      case name, produces, of, rule, coefficient, status, under, when, documents, `where`, label,
        unit, reader
      case withDocuments = "with_documents"
    }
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

    /// Whether the identity is solved with its modifiers applied.
    let modifiers: Bool?

    /// How the identity runs as the variable rises; rising when absent.
    let direction: Direction?
    let capped: Bool?

    /// Inputs pinned to an identity's value at each trial.
    let binds: [String: String]?
    let samples: [Double]?

    enum Direction: String, Decodable {
      case rising, falling
    }
  }

  struct Composite: Decodable, Sendable {
    let name: String

    let kind: Kind

    /// Role to identity.
    let parts: [String: String]
    let label: String

    enum Kind: String, Decodable, Sendable {
      case range, schedule
    }
  }

  struct Limit: Decodable {
    let name: String
    let value: LimitValue
    let unit: String?
    let sources: [String]
    let conditions: [String: String]?
    let bounds: String?
    let side: String?
    let identities: [String]?
    let `where`: [Test]?
    let requires: [String]?
    let excludes: [String]?
    let ifGiven: Bool?
    let strict: Bool?

    /// Why a limit only recorded bounds nothing.
    let unenforced: String?
    let effectivity: [Effectivity]?

    enum CodingKeys: String, CodingKey {
      case name, value, unit, sources, conditions, bounds, side, identities, `where`, requires,
        excludes, strict, unenforced, effectivity
      case ifGiven = "if_given"
    }
  }

  /// A limiting number, the identity whose result it is, or the values it allows of an axis.
  enum LimitValue: Decodable, Sendable {
    case number(Double)
    case identity(String)
    case values([String])

    init(from decoder: any Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let values = try? container.decode([String].self) {
        self = .values(values)
      } else {
        switch try container.decode(Scalar.self) {
          case .number(let number): self = .number(number)
          case .identity(let identity): self = .identity(identity)
        }
      }
    }
  }

  struct Refusal: Decodable, Sendable {
    let kind: Kind

    /// Axis to value; a null value matches an axis the selection leaves unset.
    let conditions: [String: String?]
    let identities: [String]
    let except: [String]?
    let `where`: [Test]?
    let several: [String]?
    let reader: String?
    let reason: String
    let sources: [String]

    enum Kind: String, Decodable, Sendable {
      case unsupported, unextracted, ineffective, unselected
    }
  }
}
