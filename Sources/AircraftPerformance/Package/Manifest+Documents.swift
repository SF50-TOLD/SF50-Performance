extension Manifest {
  struct Document: Decodable, Sendable {
    let title: String
    let kind: String
    let status: String
    let statuses: [String]
    let partNumber: String
    let revision: String
    let appliesTo: [String]
    let excludes: [String]
    let always: Bool?
    let effectivity: [Effectivity]
    let errata: [Erratum]

    enum CodingKeys: String, CodingKey {
      case title, kind, status, statuses, revision, excludes, always, effectivity, errata
      case partNumber = "part_number"
      case appliesTo = "applies_to"
    }
  }

  struct Modification: Decodable, Sendable {
    let kind: String
    let title: String
    let sources: [String]
  }

  /// One clause of the airframes a document, variation value or limit is for.
  struct Effectivity: Decodable, Sendable {
    let text: String
    let sources: [String]
    let models: [String]
    let serials: [SerialRange]
    let modelYears: [YearRange]
    let requires: [String]
    let excludes: [String]
    let serialSuffix: String

    enum CodingKeys: String, CodingKey {
      case text, sources, models, serials, requires, excludes
      case modelYears = "model_years"
      case serialSuffix = "serial_suffix"
    }

    struct SerialRange: Decodable, Sendable {
      let prefix: String
      let first: Int
      let last: Int?
    }

    struct YearRange: Decodable, Sendable {
      let first: Int
      let last: Int?
    }
  }

  /// A misprint the package corrects, in a table's cell or a modifier's constant.
  struct Erratum: Decodable, Sendable {
    let table: String?
    let cell: [String: Double]?
    let modifier: String?
    let printed: Printed
    let corrected: Double
    let status: String?
    let reason: String
    let sources: [String]

    /// What the manual prints: a number, or characters that aren't one.
    enum Printed: Decodable, Sendable {
      case number(Double)
      case characters(String)

      init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
          self = .number(number)
        } else {
          self = .characters(try container.decode(String.self))
        }
      }
    }
  }
}
