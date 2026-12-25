/// The values a search may try: the ends of its range, and every multiple of its step between
/// them.
struct SearchGrid {
  private static let tolerance = 1e-6

  /// The values, from the lowest.
  let values: [Double]

  /// The values of a range, or none where its bottom is above its top.
  init(from floor: Double, to ceiling: Double, by step: Double) {
    guard floor <= ceiling + Self.tolerance else {
      values = []
      return
    }
    let first = ((floor + Self.tolerance) / step).rounded(.down) + 1
    let multiples = stride(from: first * step, to: ceiling - Self.tolerance, by: step)
    values = [floor] + multiples + (ceiling - floor > Self.tolerance ? [ceiling] : [])
  }
}
