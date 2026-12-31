import XCTest

final class FakeDataGeneratorTests: XCTestCase {
    private let sets = (1...50).map { FakeDataGenerator(seed: $0).year() }

    func testSameSeedGivesSameRows() {
        XCTAssertEqual(FakeDataGenerator(seed: 7).year(), FakeDataGenerator(seed: 7).year())
        XCTAssertNotEqual(FakeDataGenerator(seed: 7).year(), FakeDataGenerator(seed: 8).year())
    }

    func testEveryDateIsARealDayInTheAllowedYear() throws {
        let format = Date.ISO8601FormatStyle().year().month().day()
        for row in sets.joined() {
            XCTAssertNotNil(row.date.wholeMatch(of: /2001-\d{2}-\d{2}/))
            XCTAssertEqual(try format.parse(row.date).formatted(format), row.date)
        }
    }

    func testEveryNameSaysFake() {
        for row in sets.joined() {
            for name in [row.account, row.payee, row.category].compactMap({ $0 }) {
                XCTAssertTrue(name.contains(/\bFake\b/))
            }
        }
    }

    func testRowsAreInDateOrderWithUniqueIDs() {
        for rows in sets {
            XCTAssertEqual(rows.map(\.date), rows.map(\.date).sorted())
            XCTAssertEqual(rows.map(\.id), Array(rows.indices))
        }
    }

    func testTransfersCancelOut() {
        for rows in sets {
            let transfers = rows.filter { $0.category == nil }
            XCTAssertEqual(transfers.count, 24)
            XCTAssertEqual(transfers.reduce(0) { $0 + $1.cents }, 0)
        }
    }

    func testEveryMonthHasIdenticalCoffeesAndARefund() {
        for rows in sets {
            let coffees = Dictionary(grouping: rows.filter { $0.payee == "Fake Coffee" }) { $0.date }
            XCTAssertEqual(coffees.count, 12)
            for pair in coffees.values {
                XCTAssertEqual(pair.count, 2)
                XCTAssertEqual(Set(pair.map(\.cents)).count, 1)
            }
            XCTAssertEqual(rows.filter { $0.category == "Fake Clothing" && $0.cents > 0 }.count, 12)
        }
    }

    func testSizeCanBeChosen() {
        let fixed = FakeDataGenerator(seed: 1).year(purchasesPerMonth: 0).count
        XCTAssertEqual(FakeDataGenerator(seed: 1).year(purchasesPerMonth: 100).count, fixed + 1_200)
    }
}
