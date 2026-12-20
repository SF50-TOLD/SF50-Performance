import Foundation

/// An equation from a configuration's `regressions/` directory, in equation format 1.0.
///
/// Data-Extraction's `docs/data-package.md` specifies the format under "Equations". A `logistic`
/// equation answers a yes-or-no table: 1 where its inputs are classified inside the envelope, else 0.
struct PackageEquation: Sendable {
  let name: String
  let variables: [String]
  private let form: Form

  init(url: URL) throws(Refusal) {
    let file: File
    do {
      file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    } catch {
      throw Refusal(.invalidPackage, "\(url.lastPathComponent) can't be read: \(error)")
    }
    guard file.version == "1.0" else {
      throw Refusal(.invalidPackage, "\(file.name) is equation version \(file.version)")
    }
    name = file.name
    variables = file.variables
    form = try Form(file)
  }

  fileprivate static func value(
    of variable: String,
    in values: [String: Double],
    equation: String
  ) throws(Refusal) -> Double {
    guard let value = values[variable] else {
      throw Refusal(.invalid, "\(equation) needs \(variable)")
    }
    return value
  }

  /// The equation's value where its variables take `values`.
  func value(_ values: [String: Double]) throws(Refusal) -> Double {
    switch form {
      case .polynomial(let polynomial): return try polynomial.value(variables, values, name: name)
      case let .linear(slope, intercept):
        guard let variable = variables.first else {
          throw Refusal(.invalidPackage, "\(name) is a linear equation without a variable")
        }
        return slope * (try Self.value(of: variable, in: values, equation: name)) + intercept
      case .constant(let value): return value
      case .piecewise(let breakpoints):
        for breakpoint in breakpoints {
          let x = try Self.value(of: breakpoint.variable, in: values, equation: name)
          if breakpoint.comparison.holds(x, breakpoint.threshold) {
            return try breakpoint.result.value(x: x, variables: variables, values, name: name)
          }
        }
        throw Refusal(.invalidPackage, "\(name) has no breakpoint for \(values)")
      case .logistic(let logistic): return try logistic.value(variables, values, name: name)
    }
  }

  private enum Form: Sendable {
    case polynomial(Polynomial)
    case linear(slope: Double, intercept: Double)
    case constant(Double)
    case piecewise([Breakpoint])
    case logistic(Logistic)

    init(_ file: File) throws(Refusal) {
      let body = file.equation
      switch file.type {
        case "polynomial":
          self = .polynomial(try Polynomial(body, name: file.name))
        case "linear":
          guard let slope = body.slope, let intercept = body.intercept else {
            throw Refusal(.invalidPackage, "\(file.name) is a linear equation without its terms")
          }
          self = .linear(slope: slope, intercept: intercept)
        case "constant":
          guard let value = body.value else {
            throw Refusal(.invalidPackage, "\(file.name) is a constant equation without its value")
          }
          self = .constant(value)
        case "piecewise":
          guard let breakpoints = body.breakpoints else {
            throw Refusal(.invalidPackage, "\(file.name) is piecewise without breakpoints")
          }
          self = .piecewise(
            try breakpoints.map { entry throws(Refusal) in try Breakpoint(entry, name: file.name) }
          )
        case "logistic":
          self = .logistic(try Logistic(body, name: file.name))
        default:
          throw Refusal(.invalidPackage, "\(file.name) is of unknown type \(file.type)")
      }
    }
  }

  private struct Polynomial: Sendable {
    let intercept: Double
    let terms: [(coefficient: Double, powers: [Int])]

    init(_ body: File.Body, name: String) throws(Refusal) {
      guard let intercept = body.intercept, let terms = body.terms else {
        throw Refusal(.invalidPackage, "\(name) is a polynomial without its terms")
      }
      self.intercept = intercept
      self.terms = terms.map { ($0.coefficient, $0.powers) }
    }

    func value(
      _ variables: [String],
      _ values: [String: Double],
      name: String
    ) throws(Refusal) -> Double {
      var operands = [Double]()
      for variable in variables {
        operands.append(try PackageEquation.value(of: variable, in: values, equation: name))
      }
      var products = [Double]()
      for term in terms {
        guard term.powers.count == operands.count else {
          throw Refusal(
            .invalidPackage,
            "\(name) has a term whose powers don't match its variables"
          )
        }
        let product = zip(operands, term.powers).reduce(1.0) { $0 * pow($1.0, Double($1.1)) }
        products.append(term.coefficient * product)
      }
      return intercept + compensatedSum(products)
    }
  }

  private struct Logistic: Sendable {
    let normalization: [String: (offset: Double, scale: Double)]
    let intercept: Double
    let coefficients: [(features: [String], coefficient: Double)]
    let threshold: Double

    init(_ body: File.Body, name: String) throws(Refusal) {
      guard let normalization = body.normalization, let intercept = body.intercept,
        let coefficients = body.coefficients, let threshold = body.threshold
      else {
        throw Refusal(.invalidPackage, "\(name) is a logistic equation without its terms")
      }
      self.normalization = normalization.mapValues { ($0.offset, $0.scale) }
      self.intercept = intercept
      self.coefficients = coefficients.map { ($0.features, $0.coefficient) }
      self.threshold = threshold
    }

    /// 1 where the logistic function of the normalized features' polynomial exceeds the threshold,
    /// else 0. A feature names a variable by its first letter.
    func value(
      _ variables: [String],
      _ values: [String: Double],
      name: String
    ) throws(Refusal) -> Double {
      let letters = Dictionary(variables.map { (String($0.prefix(1)), $0) }) { $1 }
      var normalized = [String: Double]()
      for (variable, scaling) in normalization {
        let value = try PackageEquation.value(of: variable, in: values, equation: name)
        normalized[variable] = (value - scaling.offset) / scaling.scale
      }
      var products = [Double]()
      for term in coefficients {
        var product = 1.0
        for feature in term.features {
          guard let variable = letters[feature], let value = normalized[variable] else {
            throw Refusal(.invalidPackage, "\(name) has a feature \(feature) it doesn't normalize")
          }
          product *= value
        }
        products.append(term.coefficient * product)
      }
      let logit = intercept + compensatedSum(products)
      return 1 / (1 + exp(-logit)) > threshold ? 1 : 0
    }
  }

  private struct Breakpoint: Sendable {
    let variable: String
    let comparison: Test.Comparison
    let threshold: Double
    let result: Result

    init(_ entry: File.Body.Breakpoint, name: String) throws(Refusal) {
      guard let comparison = Test.Comparison(rawValue: entry.condition.operator) else {
        throw Refusal(
          .invalidPackage,
          "\(name) compares with unknown operator \(entry.condition.operator)"
        )
      }
      variable = entry.condition.variable
      self.comparison = comparison
      threshold = entry.condition.value
      result = try Result(entry.result, name: name)
    }

    enum Result: Sendable {
      case constant(Double)
      case linear(slope: Double, intercept: Double, minimum: Double?, maximum: Double?)
      case polynomial(Polynomial)

      init(_ body: File.Body, name: String) throws(Refusal) {
        switch body.type {
          case "constant":
            guard let value = body.value else {
              throw Refusal(.invalidPackage, "\(name) has a constant result without its value")
            }
            self = .constant(value)
          case "linear":
            guard let slope = body.slope, let intercept = body.intercept else {
              throw Refusal(.invalidPackage, "\(name) has a linear result without its terms")
            }
            self = .linear(
              slope: slope,
              intercept: intercept,
              minimum: body.minValue,
              maximum: body.maxValue
            )
          case "polynomial":
            self = .polynomial(try Polynomial(body, name: name))
          default:
            throw Refusal(
              .invalidPackage,
              "\(name) has a result of unknown type \(body.type ?? "none")"
            )
        }
      }

      func value(
        x: Double,
        variables: [String],
        _ values: [String: Double],
        name: String
      ) throws(Refusal) -> Double {
        switch self {
          case .constant(let value): return value
          case let .linear(slope, intercept, minimum, maximum):
            let value = slope * x + intercept
            return min(max(value, minimum ?? value), maximum ?? value)
          case .polynomial(let polynomial):
            return try polynomial.value(variables, values, name: name)
        }
      }
    }
  }

  private struct File: Decodable {
    let version: String
    let name: String
    let type: String
    let variables: [String]
    let equation: Body

    struct Body: Decodable {
      let type: String?
      let intercept: Double?
      let terms: [Term]?
      let slope: Double?
      let value: Double?
      let minValue: Double?
      let maxValue: Double?
      let breakpoints: [Breakpoint]?
      let normalization: [String: Scaling]?
      let coefficients: [Coefficient]?
      let threshold: Double?

      enum CodingKeys: String, CodingKey {
        case type, intercept, terms, slope, value, breakpoints, normalization, coefficients,
          threshold
        case minValue = "min_value"
        case maxValue = "max_value"
      }

      struct Term: Decodable {
        let coefficient: Double
        let powers: [Int]
      }

      struct Scaling: Decodable {
        let offset: Double
        let scale: Double
      }

      struct Coefficient: Decodable {
        let features: [String]
        let coefficient: Double
      }

      struct Breakpoint: Decodable {
        let condition: Condition
        let result: Body

        struct Condition: Decodable {
          let variable: String
          let `operator`: String
          let value: Double
        }
      }
    }
  }
}
