import Foundation

/// The rows of a table's CSV as numbers, in file order, up to the first that can't be read.
struct PrintedRows {
  private static let comma = UInt8(ascii: ",")

  /// How many inputs each row has before its value.
  let inputs: Int

  /// The first row that isn't one finite number for each column.
  private(set) var unreadable: String?

  /// Every row's numbers, one row after another.
  private var numbers = [Double]()

  /// The rows ordered by their inputs in CSV order, those that print the same cell in file order.
  var ascending: [Int] {
    (0..<numbers.count / (inputs + 1)).sorted { first, second in
      let input = firstDifference(first, second)
      return input == inputs ? first < second : point(first, input) < point(second, input)
    }
  }

  /// - Throws: A ``Refusal`` where the CSV is empty, or its columns aren't the table's inputs and a
  ///   value.
  init(_ csv: String, of table: PackageTable) throws(Refusal) {
    inputs = table.inputs.count
    let lines = Self.lines(of: csv)
    guard let header = lines.first.flatMap({ String(bytes: $0, encoding: .utf8) }) else {
      throw Refusal(.invalidPackage, "\(table.key) is empty")
    }
    let columns = header.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    guard Array(columns.dropLast()) == table.inputs else {
      throw Refusal(
        .invalidPackage,
        "\(table.key) has columns \(Array(columns.dropLast())), but the manifest declares \(table.inputs)"
      )
    }
    numbers.reserveCapacity((lines.count - 1) * columns.count)
    for line in lines.dropFirst() {
      let end = numbers.count
      guard append(line) else {
        numbers.removeSubrange(end...)
        unreadable = String(bytes: line, encoding: .utf8)
        return
      }
    }
  }

  /// The lines that aren't empty, as UTF-8.
  private static func lines(of csv: String) -> [ArraySlice<UInt8>] {
    // Every line break in ASCII is one of these bytes, and Unicode's others become one.
    let isASCII = csv.utf8.allSatisfy { $0 < 0x80 }
    let text = isASCII ? csv : csv.split(whereSeparator: \.isNewline).joined(separator: "\n")
    return Array(text.utf8).split { (0x0A...0x0D).contains($0) }
  }

  /// An input of a row.
  func point(_ row: Int, _ input: Int) -> Double { numbers[row * (inputs + 1) + input] }

  /// Every input of a row.
  func point(_ row: Int) -> [Double] { (0..<inputs).map { point(row, $0) } }

  /// The value a row prints.
  func value(_ row: Int) -> Double { point(row, inputs) }

  /// The first input at which two rows differ, or the number of inputs where they print one cell.
  func firstDifference(_ first: Int, _ second: Int) -> Int {
    (0..<inputs).first { point(first, $0) != point(second, $0) } ?? inputs
  }

  /// The first row in the file to print a cell that an earlier one does, given the rows in
  /// ``ascending`` order.
  func firstRepeated(among order: [Int]) -> Int? {
    zip(order, order.dropFirst())
      .filter { firstDifference($0, $1) == inputs }
      .map(\.1)
      .min()
  }

  /// Adds a row's numbers, or those before the one it fails at and returns false where it isn't one
  /// finite number for each column.
  private mutating func append(_ line: ArraySlice<UInt8>) -> Bool {
    var rest = line
    var fields = 0
    while true {
      let end = rest.firstIndex(of: Self.comma) ?? rest.endIndex
      guard let number = Double(field: rest[..<end]), number.isFinite else { return false }
      numbers.append(number)
      fields += 1
      guard end < rest.endIndex else { return fields == inputs + 1 }
      rest = rest[(end + 1)...]
    }
  }
}

extension Double {
  private static let digits = UInt8(ascii: "0")...UInt8(ascii: "9")

  /// The powers of ten that ``init(plainDecimal:)`` divides by, each of them exact.
  private static let powersOfTen: [Double] = [
    1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15
  ]

  /// The number a CSV's field holds, with any spaces around it but no byte order mark.
  init?(field: ArraySlice<UInt8>) {
    if let number = Self(plainDecimal: field) {
      self = number
    } else if let text = String(validating: field, as: UTF8.self) {
      self.init(text.trimmingCharacters(in: .whitespaces))
    } else {
      return nil
    }
  }

  /// The number an optional minus sign, digits and an optional decimal part write, when there are few
  /// enough digits for it to be the nearest there is: it is then one division of two exact numbers.
  /// Nil for anything else, which may still be a number.
  private init?(plainDecimal field: ArraySlice<UInt8>) {
    let isNegative = field.first == UInt8(ascii: "-")
    let magnitude = isNegative ? field.dropFirst() : field
    guard let first = magnitude.first, let last = magnitude.last, Self.digits.contains(first),
      Self.digits.contains(last), magnitude.count < Self.powersOfTen.count
    else { return nil }
    var digits: UInt64 = 0
    var point: Int?
    for (index, byte) in zip(magnitude.indices, magnitude) {
      if Self.digits.contains(byte) {
        digits = digits * 10 + UInt64(byte - UInt8(ascii: "0"))
      } else if byte == UInt8(ascii: "."), point == nil {
        point = index
      } else {
        return nil
      }
    }
    let decimals = point.map { magnitude.endIndex - 1 - $0 } ?? 0
    let number = Self(digits) / Self.powersOfTen[decimals]
    self = isNegative ? -number : number
  }
}
