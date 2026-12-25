extension Manifest {
  struct Table: Decodable {
    let identity: String
    let phase: String
    let quantity: String
    let unit: String
    let inputs: [Input]
    let conditions: [String: String]
    let `where`: [Test]
    let datum: String?
    let obstacle: Obstacle?
    let status: String
    let equation: String?
    let hold: [String: String]
    let unbounded: [String: String]?
    let extrapolation: [String: [Double?]]?
    let checks: [Check]

    /// The worse side of each input that has another here than its variable gives, nil for one with
    /// none.
    let conservative: [String: WorseSide?]?

    /// The keys of the tables this one takes the place of wherever both apply.
    let supersedes: [String]?

    /// What its printed figures already allow for.
    let assumptions: [Assumption]?

    struct Assumption: Decodable {
      let name: String
      let text: String?
      let value: Double?
      let unit: String?
    }

    struct Obstacle: Decodable {
      let height: Double?
      let input: String?
      let unit: String
    }

    struct Input: Decodable {
      let name: String
      let unit: String
      let values: [String]?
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
    case monotonic(Monotonic)
    case unknown(String)

    init(from decoder: any Decoder) throws {
      let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)
      switch type {
        case "worked-example": self = .workedExample(try WorkedExample(from: decoder))
        case "ordering": self = .ordering(try Ordering(from: decoder))
        case "grid": self = .grid(try Grid(from: decoder))
        case "printed": self = .printed(try Printed(from: decoder))
        case "monotonic": self = .monotonic(try Monotonic(from: decoder))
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
      let model: String?
      let serial: String?
      let modelYear: Int?

      enum CodingKeys: String, CodingKey {
        case inputs, conditions, expected, tolerance, mode, source, modifiers, start, given,
          unreproduced, unpublished, embodied, model, serial
        case refusedWith = "refused_with"
        case modelYear = "model_year"
      }
    }

    struct Ordering: Decodable {
      let lower: String
      let upper: String
      let over: [String: [Double]]?
      let conditions: [String: String]?
      let embodied: [String]?
      let model: String?
      let serial: String?
      let modelYear: Int?

      enum CodingKeys: String, CodingKey {
        case lower, upper, over, conditions, embodied, model, serial
        case modelYear = "model_year"
      }
    }

    struct Grid: Decodable {
      let axes: [String: [Double]]?
      let complete: Bool
      let cells: [[String: Double]]?
    }

    struct Printed: Decodable {
      let tables: [String]
    }

    struct Monotonic: Decodable {
      let solution: String
      let over: [String: [Double]]
      let conditions: [String: String]?
      let embodied: [String]?
      let model: String?
      let serial: String?
      let modelYear: Int?

      enum CodingKeys: String, CodingKey {
        case solution, over, conditions, embodied, model, serial
        case modelYear = "model_year"
      }
    }
  }
}
