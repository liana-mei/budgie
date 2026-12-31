/// One made-up transaction, seen from one account. The real ledger model arrives in step 1.2.
struct FakeTransaction: Identifiable, Equatable, Sendable {
    let id: Int
    let date: String
    let account: String
    let payee: String
    /// Nil for a transfer between two accounts.
    let category: String?
    /// Positive adds to the account. Never a decimal.
    let cents: Int
}

/// Makes a year of made-up activity in the format the commit scan allows: dates in 2001,
/// and "Fake" in every name. The same seed always gives the same rows.
struct FakeDataGenerator: Sendable {
    static let checking = "Fake Checking"
    static let card = "Fake Card"

    private struct Shop {
        let payee: String
        let category: String
        let cents: ClosedRange<Int>
    }

    private static let shops = [
        Shop(payee: "Fake Grocer", category: "Fake Groceries", cents: 1_200...16_000),
        Shop(payee: "Fake Noodle Bar", category: "Fake Dining", cents: 900...6_500),
        Shop(payee: "Fake Hardware", category: "Fake Household", cents: 400...12_000),
        Shop(payee: "Fake Outfitter", category: "Fake Clothing", cents: 1_500...14_000),
        Shop(payee: "Fake Transit", category: "Fake Transport", cents: 250...3_000),
        Shop(payee: "Fake Cinema", category: "Fake Fun", cents: 1_100...4_000),
    ]

    let seed: UInt64

    /// Every month has pay, rent, a card payment, a refund, and two identical coffees on one day,
    /// because later steps must keep both coffees.
    func year(purchasesPerMonth: Int = 20) -> [FakeTransaction] {
        var random = SeededRandom(seed: seed)
        var drafts: [FakeTransaction] = []

        for month in 1...12 {
            func add(_ day: Int, _ account: String, _ payee: String, _ category: String?, _ cents: Int) {
                drafts.append(FakeTransaction(
                    id: drafts.count, date: Self.date(month, day),
                    account: account, payee: payee, category: category, cents: cents))
            }

            for day in [1, 15] { add(day, Self.checking, "Fake Employer", "Fake Salary", 240_000) }
            add(3, Self.checking, "Fake Landlord", "Fake Rent", -145_000)

            let coffee = Int.random(in: 350...650, using: &random)
            let coffeeDay = Int.random(in: 1...28, using: &random)
            for _ in 1...2 { add(coffeeDay, Self.card, "Fake Coffee", "Fake Dining", -coffee) }

            for _ in 0..<max(0, purchasesPerMonth) {
                let shop = Self.shops.randomElement(using: &random)!
                let account = Int.random(in: 1...4, using: &random) == 1 ? Self.checking : Self.card
                add(Int.random(in: 1...28, using: &random), account, shop.payee, shop.category,
                    -Int.random(in: shop.cents, using: &random))
            }

            add(20, Self.card, "Fake Outfitter", "Fake Clothing", Int.random(in: 1_000...5_000, using: &random))

            let payment = Int.random(in: 20_000...90_000, using: &random)
            add(25, Self.checking, "Fake Card Payment", nil, -payment)
            add(26, Self.card, "Fake Card Payment", nil, payment)
        }

        // Dates sort as text. The original order breaks ties, so the result never varies.
        return drafts
            .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            .enumerated()
            .map { index, row in
                FakeTransaction(id: index, date: row.date, account: row.account,
                                payee: row.payee, category: row.category, cents: row.cents)
            }
    }

    private static func date(_ month: Int, _ day: Int) -> String {
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "2001-\(two(month))-\(two(day))"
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
}
