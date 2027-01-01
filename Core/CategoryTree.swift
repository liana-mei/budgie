/// A category's color: one of the standard ones by name, or your own as a hex code such as "#2E86C9".
/// The names are saved, so never change them. Screens/Theme.swift says how each one looks.
public struct CategoryColor: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    /// Nil for a standard color and for `blank`.
    public let hex: UInt32?

    public static let sky = Self(name: "sky"), cobalt = Self(name: "cobalt"), lagoon = Self(name: "lagoon"), forest = Self(name: "forest")
    public static let moss = Self(name: "moss"), gold = Self(name: "gold"), amber = Self(name: "amber"), brick = Self(name: "brick")
    public static let rose = Self(name: "rose"), plum = Self(name: "plum"), violet = Self(name: "violet"), cocoa = Self(name: "cocoa")
    public static let standard = [sky, cobalt, lagoon, forest, moss, gold, amber, brick, rose, plum, violet, cocoa]

    /// Chosen for a category that shouldn't use its parent's color.
    public static let blank = Self(name: "blank")

    private init(name: String) { (rawValue, hex) = (name, nil) }

    /// Only exactly what is saved.
    public init?(rawValue: String) {
        if let named = (Self.standard + [Self.blank]).first(where: { $0.rawValue == rawValue }) {
            self = named
        } else {
            guard let color = Self(hex: rawValue), color.rawValue == rawValue else { return nil }
            self = color
        }
    }

    /// Three or six digits, with or without the "#".
    public init?(hex typed: String) {
        var digits = typed.uppercased()
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        // Checked one by one, because UInt32 also accepts a plus sign.
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }), let value = UInt32(digits, radix: 16) else { return nil }
        (rawValue, hex) = ("#" + digits, value)
    }
}

/// A category together with what depends on where it is nested.
public struct CategoryPlace: Identifiable, Hashable, Sendable, Redacted {
    public let category: BudgetCategory
    /// How many categories it is inside.
    public let depth: Int
    /// Such as "Food › Groceries".
    public let path: String
    /// Its own color, or the closest one above it. Never `blank`.
    public let color: CategoryColor?
    /// Just the name, or the path if another category has the same name.
    public let label: String

    public var id: RecordID<BudgetCategory> { category.id }
}

/// How often a category itself is used, without the ones inside it.
public struct CategoryUse: Sendable {
    /// A split counts once, however many of its lines use the category.
    public let transactions: Int
    /// Nil when it isn't used.
    public let earliest: CalendarDay?
    public let latest: CalendarDay?
}

extension Ledger {
    /// Deleted transactions don't count.
    public func use(of id: RecordID<BudgetCategory>) -> CategoryUse {
        let days = transactions.values.filter { !$0.isDeleted && $0.lines.contains { $0.category == id } }.map(\.date)
        return CategoryUse(transactions: days.count, earliest: days.min(), latest: days.max())
    }

    /// Every category you made, archived ones too, each followed by the ones inside it. Spending comes before income.
    public func categoryTree() -> [CategoryPlace] {
        let own = categories.values.filter { !$0.isBuiltIn }
        let inside = Dictionary(grouping: own, by: \.parent).mapValues { $0.sorted(by: BudgetCategory.comesFirst) }
        let uses = Dictionary(grouping: own) { $0.name.lowercased() }.mapValues(\.count)
        var places: [CategoryPlace] = []
        func add(_ category: BudgetCategory, inside outer: CategoryPlace?) {
            let path = outer.map { "\($0.path) › \(category.name)" } ?? category.name
            let color = category.color ?? outer?.color
            let place = CategoryPlace(category: category, depth: outer.map { $0.depth + 1 } ?? 0, path: path, color: color == .blank ? nil : color,
                                      label: uses[category.name.lowercased(), default: 0] > 1 ? path : category.name)
            places.append(place)
            for inner in inside[category.id] ?? [] { add(inner, inside: place) }
        }
        let top = inside[nil] ?? []
        for category in top where category.kind != .income { add(category, inside: nil) }
        for category in top where category.kind == .income { add(category, inside: nil) }
        return places
    }

    /// What to call a category where its place isn't shown. Empty if it doesn't exist.
    public func label(of id: RecordID<BudgetCategory>) -> String {
        categoryTree().first { $0.id == id }?.label ?? categories[id]?.name ?? ""
    }

    /// The categories beside each other in one place, in order.
    public func siblings(under parent: RecordID<BudgetCategory>?, isIncome: Bool) -> [BudgetCategory] {
        categories.values.filter { !$0.isBuiltIn && $0.parent == parent && ($0.kind == .income) == isIncome }.sorted(by: BudgetCategory.comesFirst)
    }

    /// Everything inside a category, however deep.
    public func descendants(of id: RecordID<BudgetCategory>) -> [BudgetCategory] {
        siblings(under: id, isIncome: categories[id]?.kind == .income).flatMap { [$0] + descendants(of: $0.id) }
    }
}

extension BudgetCategory {
    /// Ones with the same position are in name order. The ID breaks any tie left, so every device shows the same order.
    fileprivate static func comesFirst(_ a: BudgetCategory, _ b: BudgetCategory) -> Bool {
        (a.position, a.name.lowercased(), a.id.uuid.uuidString) < (b.position, b.name.lowercased(), b.id.uuid.uuidString)
    }
}
