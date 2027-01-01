import BudgieCore
import Foundation
import XCTest

final class ReviewTests: XCTestCase {
    private typealias Row = (date: String, payee: String, cents: Int, isPending: Bool)

    private let key = Data(repeating: 7, count: 32), now = Date(timeIntervalSince1970: 978_307_200)
    private let card = Account(name: "Fake Card", kind: .creditCard), checking = Account(name: "Fake Checking", kind: .checking)
    private let savings = Account(name: "Fake Savings", kind: .savings), brokerage = Account(name: "Fake Brokerage", kind: .brokerage)
    private let food = BudgetCategory(name: "Fake Food")
    private var ledger = Ledger()

    override func setUpWithError() throws {
        ledger = try Ledger(accounts: [card, checking, savings, brokerage], categories: [food], transactions: [])
    }

    @discardableResult
    private func add(_ rows: [Row], into account: Account) throws -> BankImport {
        let text = (["Status,Date,Payee,Amount"] + rows.map { "\($0.isPending ? "Pending" : "Posted"),\($0.date),\($0.payee),\(Money(cents: $0.cents).plain)" })
        let file = try BankFile(Data(text.joined(separator: "\n").utf8))
        let new = try BankImport(file, BankLayout(guessing: file, for: .checking), into: account.id, of: ledger, at: now, makeID: BankImportTests.id)
        try ledger.add(new, key: key)
        return new
    }

    @discardableResult
    private func type(_ date: String, _ payee: String, _ cents: Int, in account: Account) throws -> LedgerTransaction {
        let new = try LedgerTransaction(date: CalendarDay(date)!, payee: payee, memo: "Fake note", account: account.id,
                                        splits: [Split(food.id, Money(cents: -cents))], enteredAt: now)
        try ledger.add(new)
        return new
    }

    private func join(_ match: Match) throws { try ledger.apply(ledger.joining(match)) }
    private func separate(_ id: RecordID<LedgerTransaction>) throws { for change in try ledger.separating(everythingIn: id) { try ledger.apply(change) } }
    private func only(_ kind: Match.Kind) throws -> Match {
        let all = ledger.possibleMatches().filter { $0.kind == kind }
        XCTAssertEqual(all.count, 1)
        return try XCTUnwrap(all.first)
    }
    private var active: [LedgerTransaction] { ledger.activeTransactions() }

    private let shop: Row = ("2001-01-08", "FAKE SHOP 0423", -900, false)
    private let out: Row = ("2001-01-10", "Fake Card Payment", -5_000, false)
    private let into: Row = ("2001-01-12", "Fake Thank You", 5_000, false)

    // MARK: Typed and imported

    func testATypedPurchaseIsJoinedToTheBanks() throws {
        let typed = try type("2001-01-06", "Fake Corner Shop", -900, in: card), before = ledger
        let new = try add([shop], into: card)
        XCTAssertEqual(new.entries.map(\.outcome), [.same])
        XCTAssertEqual(active, [typed], "Payee, category, memo and date stay")
        XCTAssertEqual(ledger.balance(of: card.id).cents, -900)
        XCTAssertEqual(ledger.source(of: typed.id)?.records.map(\.row.payee), ["FAKE SHOP 0423"])
        XCTAssertEqual(ledger.toReview, [typed.id])
        let row = try XCTUnwrap(ledger.register().first)
        XCTAssertTrue(row.isMatched && row.isToReview && row.isImported)
        XCTAssertEqual(try add([shop], into: card).entries.map(\.outcome), [.alreadyImported])

        // The name you gave it is used from then on.
        XCTAssertEqual(PayeeNames(ledger).name(for: "FAKE SHOP 0777"), "Fake Corner Shop")

        try separate(typed.id)
        XCTAssertEqual(active.map(\.payee), ["Fake Corner Shop", "Fake Shop"])
        XCTAssertEqual(ledger.balance(of: card.id).cents, -1_800)
        XCTAssertEqual(ledger.toReview.count, 1)
        XCTAssertFalse(ledger.toReview.contains(typed.id))
        try add([out], into: card)
        XCTAssertEqual(active.count, 3, "A later import leaves what was separated alone")
        XCTAssertEqual(before.transactions[typed.id], ledger.transactions[typed.id])
    }

    func testSeveralPossibleMatchesAreLeftForYou() throws {
        let typed = [try type("2001-01-06", "Fake Shop", -900, in: card), try type("2001-01-07", "Fake Shop", -900, in: card)]
        try add([shop], into: card)
        XCTAssertEqual(active.count, 3)
        let matches = ledger.possibleMatches()
        XCTAssertEqual(Set(matches.map(\.kept)), Set(typed.map(\.id)))
        try join(matches[0])
        XCTAssertEqual(active.count, 2)
        XCTAssertEqual(ledger.possibleMatches(), [], "One bank row goes with one purchase")
    }

    func testWhatIsNotAMatch() throws {
        try type("2001-01-02", "Fake Early", -900, in: card)
        try type("2001-01-08", "Fake Other Account", -900, in: checking)
        try type("2001-01-08", "Fake Other Amount", -901, in: card)
        try ledger.setOpeningBalance(of: card.id, to: Money(cents: -900), on: CalendarDay("2001-01-08")!)
        try ledger.setDeleted(true, type("2001-01-08", "Fake Deleted", -900, in: card).id)
        try add([shop], into: card)
        XCTAssertEqual(ledger.possibleMatches(), [])
        XCTAssertEqual(ledger.toReview.count, 1)
    }

    func testATypedTransferTakesBothSides() throws {
        let typed = try ledger.transfer(Money(cents: 5_000), from: checking.id, to: card.id, on: CalendarDay("2001-01-10")!, payee: "Fake Payment", enteredAt: now)
        try add([out], into: checking)
        try ledger.apply(ledger.approving([typed.id]))
        XCTAssertEqual(ledger.toReview, [])
        try add([into], into: card)
        XCTAssertEqual(active, [typed])
        XCTAssertEqual(ledger.toReview, [typed.id], "The second side is new")
        XCTAssertEqual(ledger.source(of: typed.id)?.records.count, 2)
    }

    // MARK: Transfers

    func testTheTwoSidesOfATransferBecomeOne() throws {
        for isOutFirst in [true, false] {
            try setUpWithError()
            try add(isOutFirst ? [out] : [into], into: isOutFirst ? checking : card)
            let before = ledger
            let new = try add(isOutFirst ? [into] : [out], into: isOutFirst ? card : checking)
            XCTAssertEqual(new.entries.map(\.outcome), [.transfer])
            XCTAssertEqual(active.map(\.payee), ["Fake Card Payment"], "The side the money left is kept")
            XCTAssertEqual(ledger.balance(of: checking.id).cents, -5_000)
            XCTAssertEqual(ledger.balance(of: card.id).cents, 5_000)
            XCTAssertTrue(active[0].lines.allSatisfy { $0.category == nil })
            XCTAssertEqual(ledger.register().count, 1, "One row while it is being reviewed")
            XCTAssertEqual(PayeeNames(ledger).name(for: "Fake Thank You"), "Fake Thank You", "Nobody renamed it")
            let joined = ledger

            try separate(active[0].id)
            XCTAssertEqual(Set(active.map(\.payee)), ["Fake Card Payment", "Fake Thank You"])
            XCTAssertTrue(active.allSatisfy { $0.lines.contains { $0.category == BudgetCategory.uncategorized.id } })
            XCTAssertEqual(ledger.balances(), joined.balances())
            try join(only(.transfer))
            XCTAssertTrue(ledger == joined, "And back again")

            try ledger.undo(new)
            XCTAssertEqual(ledger.transactions.values.filter { !$0.isDeleted }, before.transactions.values.filter { !$0.isDeleted })
            try ledger.add(new, key: key)
            XCTAssertTrue(ledger == joined)
        }
    }

    func testMoneyCrossingTheEdgeOfTheBudgetIsNotJoined() throws {
        try add([out], into: checking)
        try add([into], into: brokerage)
        XCTAssertEqual(active.count, 2)
        XCTAssertEqual(ledger.possibleMatches(), [])
    }

    func testTwoPossibleOtherSidesAreLeftForYou() throws {
        try add([into], into: card)
        try add([into], into: savings)
        try add([out], into: checking)
        XCTAssertEqual(active.count, 3)
        XCTAssertEqual(ledger.possibleMatches().map(\.kind), [.transfer, .transfer])
    }

    func testACategorizedPurchaseIsNotHalfOfATransfer() throws {
        try add([out], into: checking)
        var sorted = active[0]
        sorted = try LedgerTransaction(id: sorted.id, date: sorted.date, payee: sorted.payee, account: checking.id, splits: [Split(food.id, Money(cents: 5_000))])
        try ledger.update(sorted)
        try add([into], into: card)
        XCTAssertEqual(active.count, 2)
    }

    func testWhatYouChangedIsNotHiddenByAnImport() throws {
        try add([into], into: card)
        var edited = active[0]
        edited.memo = "Fake note"
        try ledger.update(edited)
        try add([out], into: checking)
        XCTAssertEqual(active.count, 2, "Left for you")
        try join(only(.transfer))
        XCTAssertEqual(active.map(\.memo), ["Fake note"])
    }

    func testOneMovedToAnotherAccountDoesNotMatchItself() throws {
        try add([out], into: card)
        let entry = active[0]
        try ledger.update(LedgerTransaction(id: entry.id, date: entry.date, payee: entry.payee, account: checking.id,
                                            splits: [Split(BudgetCategory.uncategorized.id, Money(cents: 5_000))]))
        XCTAssertEqual(ledger.toReview, [entry.id])
        XCTAssertEqual(ledger.possibleMatches(), [])
    }

    // MARK: Pending

    private let held: Row = ("2001-01-05", "Fake Diner", -2_000, true), tipped: Row = ("2001-01-08", "Fake Diner", -2_400, false)

    func testAPendingOneWithATipIsMatchedByHand() throws {
        try add([held], into: card)
        let id = try XCTUnwrap(ledger.pendingTransactions.first), early = try XCTUnwrap(ledger.transactions[id])
        XCTAssertEqual(ledger.toReview, [], "Not while it is pending")
        XCTAssertTrue(ledger.approving([id]).isEmpty)
        try ledger.update(LedgerTransaction(id: id, date: early.date, payee: "Fake Dinner", memo: "Fake note", account: card.id, splits: [Split(food.id, Money(cents: 2_000))]))
        try add([held, tipped], into: card)
        XCTAssertEqual(ledger.pendingTransactions, [id], "Too different to settle by itself")

        try join(only(.pending))
        XCTAssertEqual(ledger.pendingTransactions, [])
        let final = try XCTUnwrap(active.first)
        XCTAssertEqual(active.count, 1)
        XCTAssertEqual([final.payee, final.memo, final.date.text], ["Fake Dinner", "Fake note", "2001-01-08"])
        XCTAssertEqual(final.lines, [.account(card.id, Money(cents: -2_400)), .category(food.id, Money(cents: 2_400))])
        XCTAssertEqual(ledger.source(of: final.id)?.records.map(\.row.isPending), [false, true])
        XCTAssertEqual(try add([held, tipped], into: card).entries.map(\.outcome), [.alreadyImported, .alreadyImported])

        try separate(final.id)
        XCTAssertEqual(ledger.pendingTransactions, [id])
        XCTAssertEqual(ledger.transactions[id]?.payee, "Fake Dinner")
    }

    func testAPendingOneThatSettlesWaitsForReviewThen() throws {
        try add([("2001-01-05", "Fake Hotel", -7_000, true)], into: card)
        try add([("2001-01-07", "Fake Hotel", -7_000, false)], into: card)
        XCTAssertEqual(ledger.toReview, Set(active.map(\.id)))
        XCTAssertEqual(active.count, 1)
    }

    /// A pending card credit is matched to its final version, which then turns out to be half of a transfer.
    func testSomethingJoinedTwiceComesApartInOrder() throws {
        try add([("2001-01-09", "Fake Credit", 4_000, true)], into: card)
        try add([into], into: card)
        try join(only(.pending))
        let before = ledger
        try add([out], into: checking)
        let whole = try XCTUnwrap(active.first)
        XCTAssertEqual(active.count, 1)
        XCTAssertEqual(ledger.source(of: whole.id)?.records.count, 3)

        let far = try XCTUnwrap(ledger.bankRows.values.first { $0.joined?.kind == .transfer })
        try ledger.apply(ledger.separating(far.id))
        XCTAssertEqual(active.count, 2)
        XCTAssertEqual(ledger.pendingTransactions, [], "The pending one went along")
        for (id, row) in before.bankRows { XCTAssertTrue(ledger.bankRows[id] == row) }

        try join(only(.transfer))
        try separate(whole.id)
        XCTAssertEqual(active.count, 2)
        XCTAssertFalse(ledger.bankRows.values.contains { $0.transaction == whole.id && $0.joined != nil })
    }

    // MARK: Approving and order

    func testPendingThenReviewThenTheRest() throws {
        try type("2001-01-20", "Fake Typed", -100, in: card)
        try add([held, shop, ("2001-01-09", "Fake Store", -300, false)], into: card)
        XCTAssertEqual(ledger.register().map(\.payee), ["Fake Diner", "Fake Store", "Fake Shop", "Fake Typed"])
        XCTAssertEqual(ledger.register(for: card.id).map(\.payee), ["Fake Diner", "Fake Typed", "Fake Store", "Fake Shop"], "One account stays in order")
        let before = ledger, change = ledger.approving(ledger.toReview)
        try ledger.apply(change)
        XCTAssertEqual(ledger.register().map(\.payee), ["Fake Diner", "Fake Typed", "Fake Store", "Fake Shop"])
        XCTAssertEqual(ledger.balances(), before.balances())
        XCTAssertThrowsError(try ledger.apply(change), "Already done")
        try ledger.undo(change)
        XCTAssertTrue(ledger == before)
    }
}
