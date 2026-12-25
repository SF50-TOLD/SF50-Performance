extension Manifest {
  struct Configuration: Decodable {
    let base: String
    let supplements: [String]
    let tables: [String: String]

    /// Positions in the manifest's `notes`.
    let notes: [Int]

    /// Positions in the manifest's `limits`.
    let limits: [Int]

    /// Positions in the manifest's `refusals`.
    let refusals: [Int]

    /// What the configuration overrides of an axis, by axis.
    let variations: [String: VariationOverride]?
  }

  struct VariationOverride: Decodable, Sendable {
    let baseline: Baseline
    let labels: [String: String]
    let absent: [String]

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      if !container.contains(.baseline) {
        baseline = .unchanged
      } else if try container.decodeNil(forKey: .baseline) {
        baseline = .removed
      } else {
        baseline = .replaced(try container.decode(String.self, forKey: .baseline))
      }
      labels = try container.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
      absent = try container.decodeIfPresent([String].self, forKey: .absent) ?? []
    }

    private enum CodingKeys: String, CodingKey { case baseline, labels, absent }

    /// What becomes of the axis's baseline, which an absent key and a null one say differently.
    enum Baseline: Sendable, Equatable {
      case unchanged
      case removed
      case replaced(String)
    }
  }

  struct Variation: Decodable {
    let kind: String
    let baseline: String?
    let description: String
    let sources: [String]

    /// The value names in the order they are listed to a user.
    let order: [String]
    let values: [String: Value]

    /// Whether the axis holds several values at once.
    let multiple: Bool?

    struct Value: Decodable {
      let label: String
      let implies: [String: String]
      let effectivity: [Effectivity]
    }
  }

  struct Variable: Decodable {
    let role: AircraftPerformance.VariableDeclaration.Role
    let units: [String]
    let conservative: WorseSide?
    let opposes: String?
    let derivation: Derivation?

    struct Derivation: Decodable {
      let rule: String
      let of: [String]
    }
  }
}
