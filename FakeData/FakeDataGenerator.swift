import BudgieCore
import Foundation

/// Makes a year of made-up activity in the format the commit scan allows: dates in 2001,
/// and "Fake" in every name. The same seed always gives the same ledger, IDs included.
struct FakeDataGenerator: Sendable {
    private struct Shop {
        let payee: String
        let category: String
        let cents: ClosedRange<Int>
    }

    /// The categories that hold others.
    private static let nested: [(String, CategoryColor, [String])] = [
        ("Fake Food", .moss, ["Fake Groceries", "Fake Dining"]), ("Fake Home", .violet, ["Fake Rent", "Fake Household"]),
    ]

    private static let shops = [
        Shop(payee: "Fake Grocer", category: "Fake Groceries", cents: 1_200...16_000),
        Shop(payee: "Fake Noodle Bar", category: "Fake Dining", cents: 900...6_500),
        Shop(payee: "Fake Hardware", category: "Fake Household", cents: 400...12_000),
        Shop(payee: "Fake Outfitter", category: "Fake Clothing", cents: 1_500...14_000),
        Shop(payee: "Fake Transit", category: "Fake Transport", cents: 250...3_000),
        Shop(payee: "Fake Cinema", category: "Fake Fun", cents: 1_100...4_000),
    ]

    /// What each category is given every month.
    private static let budget = [
        ("Fake Rent", 145_000), ("Fake Groceries", 35_000), ("Fake Dining", 14_000), ("Fake Household", 22_000), ("Fake Clothing", 18_000),
        ("Fake Transport", 6_000), ("Fake Fun", 8_000), ("Fake Investing", 50_000),
    ]

    let seed: UInt64

    /// Every month has the same budget, pay, rent, a split purchase, a refund, a card payment, an investment and a new
    /// brokerage balance. It also has two identical coffees on one day, because imports must keep both.
    func year(purchasesPerMonth: Int = 20) throws(LedgerError) -> Ledger {
        var random = SeededRandom(seed: seed)
        var ledger = Ledger()

        func account(_ name: String, _ kind: Account.Kind, opening cents: Int) throws(LedgerError) -> RecordID<Account> {
            let new = Account(id: .init(random.uuid()), name: name, kind: kind)
            try ledger.add(new)
            try ledger.setOpeningBalance(id: .init(random.uuid()), of: new.id, to: Money(cents: cents), on: Self.day(1, 1))
            return new.id
        }
        let checking = try account("Fake Checking", .checking, opening: 250_000)
        let card = try account("Fake Card", .creditCard, opening: -40_000)
        let brokerage = try account("Fake Brokerage", .brokerage, opening: 900_000)

        var categories: [String: RecordID<BudgetCategory>] = [:]
        for (name, color, inside) in Self.nested {
            let outer = BudgetCategory(id: .init(random.uuid()), name: name, color: color)
            try ledger.add(outer)
            for (position, name) in inside.enumerated() {
                let new = BudgetCategory(id: .init(random.uuid()), name: name, parent: outer.id, position: position)
                try ledger.add(new)
                categories[name] = new.id
            }
        }
        func category(_ name: String, isIncome: Bool = false) throws(LedgerError) -> RecordID<BudgetCategory> {
            if let known = categories[name] { return known }
            let new = BudgetCategory(id: .init(random.uuid()), name: name, isIncome: isIncome)
            try ledger.add(new)
            categories[name] = new.id
            return new.id
        }

        func enter(_ date: CalendarDay, _ account: RecordID<Account>, _ payee: String,
                   _ splits: [(category: String, cents: Int)], isIncome: Bool = false) throws(LedgerError) {
            var lines: [Split] = []
            for split in splits {
                lines.append(Split(try category(split.category, isIncome: isIncome), Money(cents: split.cents)))
            }
            try ledger.add(LedgerTransaction(id: .init(random.uuid()), date: date, payee: payee, account: account, splits: lines))
        }

        for month in 1...12 {
            for day in [1, 15] {
                try enter(Self.day(month, day), checking, "Fake Employer", [("Fake Salary", -240_000)], isIncome: true)
            }
            try enter(Self.day(month, 3), checking, "Fake Landlord", [("Fake Rent", 145_000)])

            let coffee = Int.random(in: 350...650, using: &random)
            let coffeeDay = Self.day(month, .random(in: 1...28, using: &random))
            for _ in 1...2 { try enter(coffeeDay, card, "Fake Coffee", [("Fake Dining", coffee)]) }

            for _ in 0..<max(0, purchasesPerMonth) {
                let shop = Self.shops.randomElement(using: &random)!
                let account = Int.random(in: 1...4, using: &random) == 1 ? checking : card
                try enter(Self.day(month, .random(in: 1...28, using: &random)), account, shop.payee,
                          [(shop.category, .random(in: shop.cents, using: &random))])
            }

            try enter(Self.day(month, 12), card, "Fake Superstore", [
                ("Fake Groceries", .random(in: 2_000...9_000, using: &random)),
                ("Fake Household", .random(in: 1_000...3_000, using: &random)),
            ])
            try enter(Self.day(month, 20), card, "Fake Outfitter", [("Fake Clothing", -.random(in: 1_000...5_000, using: &random))])

            try ledger.transfer(
                id: .init(random.uuid()), Money(cents: .random(in: 60_000...90_000, using: &random)),
                from: checking, to: card, on: Self.day(month, 25), payee: "Fake Card Payment")
            try ledger.transfer(
                id: .init(random.uuid()), Money(cents: 50_000), from: checking, to: brokerage,
                category: try category("Fake Investing"), on: Self.day(month, 26), payee: "Fake Transfer")

            let date = Self.day(month, 28)
            let drift = Money(cents: .random(in: -20_000...30_000, using: &random))
            try ledger.updateBalance(id: .init(random.uuid()), of: brokerage,
                                     to: ledger.balance(of: brokerage, through: date) + drift, on: date)
        }

        ledger.resetBudget(from: BudgetMonth(Self.day(1, 1)))
        for month in 1...12 {
            for (name, cents) in Self.budget {
                try ledger.assign(Money(cents: cents), to: BudgetSlot(.category(category(name)), BudgetMonth(Self.day(month, 1))))
            }
        }
        // The card's debt from before.
        try ledger.assign(Money(cents: 40_000), to: BudgetSlot(.card(card), BudgetMonth(Self.day(1, 1))))
        return ledger
    }

    private static func day(_ month: Int, _ day: Int) -> CalendarDay {
        CalendarDay(year: 2001, month: month, day: day)!
    }
}

/// SplitMix64. Swift's own generator can't be seeded. This is not for anything secret.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A normal-looking random UUID that is the same for the same seed.
    mutating func uuid() -> UUID {
        var bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &self) }
        bytes[6] = bytes[6] & 0x0F | 0x40
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
