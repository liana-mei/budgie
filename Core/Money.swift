/// US dollars as whole cents. There is no way to make one from a decimal.
public struct Money: Hashable, Comparable, Sendable, Redacted {
    public let cents: Int

    public init(cents: Int) { self.cents = cents }

    public static let zero = Money(cents: 0)

    /// The most a single line can hold. It leaves room to add up millions of lines without overflow.
    static let lineLimit = 1_000_000_000_000

    var fitsInLine: Bool { cents.magnitude <= Self.lineLimit.magnitude }

    public static func < (a: Money, b: Money) -> Bool { a.cents < b.cents }
    public static func + (a: Money, b: Money) -> Money { Money(cents: a.cents + b.cents) }
    public static func - (a: Money, b: Money) -> Money { Money(cents: a.cents - b.cents) }
    public static prefix func - (a: Money) -> Money { Money(cents: -a.cents) }
    public static func += (a: inout Money, b: Money) { a = a + b }
}

extension Sequence<Money> {
    public func total() -> Money { reduce(.zero, +) }
}
