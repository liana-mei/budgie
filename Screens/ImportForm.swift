import BudgieCore
import BudgieStorage
import Foundation

/// A bank's file being checked before it is imported.
struct ImportForm: Identifiable, Redacted {
    let id = UUID()
    let name: String
    let file: BankFile
    let ids: BankRowID
    private let ledger: Ledger
    private let now: Date
    private let names: PayeeNames

    var account: RecordID<Account>? {
        didSet {
            guard account != oldValue else { return }
            layout = Self.layout(for: account, file, ledger)
            work(from: nil)
        }
    }
    var layout: BankLayout {
        didSet { if layout != oldValue { work(from: oldValue) } }
    }
    /// Nil until an account is chosen.
    private(set) var plan: BankImport?
    /// The orders its dates could be in. Only worth asking about if there are several.
    private(set) var dateOrders: [BankDate] = []
    private(set) var countBeforeOpening = 0
    var problem: String?

    /// Without an account, it uses the only one whose last file looked like this.
    init(_ file: BankFile, named name: String, for current: RecordID<Account>?, in ledger: Ledger, at now: Date) {
        self.file = file
        self.name = name
        self.ledger = ledger
        self.now = now
        names = PayeeNames(ledger)
        ids = BankRowID(ledger.importKey)
        let known = ledger.bankLayouts.filter { $0.value.fits(file) && ledger.accounts[$0.key]?.isArchived == false }.map(\.key)
        account = current.flatMap { ledger.accounts[$0]?.isArchived == false ? $0 : nil } ?? (known.count == 1 ? known[0] : nil)
        layout = Self.layout(for: account, file, ledger)
        work(from: nil)
    }

    private static func layout(for account: RecordID<Account>?, _ file: BankFile, _ ledger: Ledger) -> BankLayout {
        if let saved = account.flatMap({ ledger.bankLayouts[$0] }), saved.fits(file) { return saved }
        return BankLayout(guessing: file, for: account.flatMap { ledger.accounts[$0]?.kind })
    }

    private mutating func work(from old: BankLayout?) {
        problem = nil
        if old?.date != layout.date {
            dateOrders = BankLayout.orders(file, date: layout.date)
            if let first = dateOrders.first, !dateOrders.contains(layout.dateOrder) { layout.dateOrder = first }
        }
        plan = nil
        guard let account else { return }
        do { plan = try BankImport(file, layout, named: name, into: account, of: ledger, names: names, at: now, makeID: ids.make) } catch { problem = error.message }
        countBeforeOpening = plan?.countBeforeOpening(in: ledger) ?? 0
    }

    var accounts: [Account] {
        ledger.accounts.values.filter { !$0.isArchived }.sorted { ($0.name.lowercased(), $0.name) < ($1.name.lowercased(), $1.name) }
    }

    var columns: [(title: String, value: Int)] { (0..<file.columnCount).map { (file.title($0), $0) } }

    /// What will happen, such as "12 new, 1 pending, 30 already imported".
    var summary: String {
        guard let plan else { return "" }
        let parts: [(BankImport.Outcome, String)] = [(.new, "new"), (.same, "already entered"), (.transfer, "matched as transfers"), (.settles, "no longer pending"), (.pending, "pending"),
                                                      (.alreadyImported, "already imported"), (.unreadable, "left out")]
        return parts.map { (plan.count($0.0), $0.1) }.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    var warnings: [String] {
        var all: [String] = []
        if let problem { all.append(problem) }
        if plan?.isEmpty == true { all.append("No new transactions to import!") }
        if let count = plan?.count(.unreadable), count > 0 {
            all.append(count == 1 ? "1 row has no clear date or amount, so it will be left out." : "\(count) rows have no clear date or amount, so they will be left out.")
        }
        if countBeforeOpening > 0 {
            all.append("\(countBeforeOpening) new \(countBeforeOpening == 1 ? "transaction is" : "transactions are") from before this account's opening balance, so the balance will change.")
        }
        return all
    }
}

extension BankFile.Problem: DetailFreeError {}

extension BankDate {
    var title: String {
        switch self {
        case .monthFirst: "Month, day, year"
        case .dayFirst: "Day, month, year"
        case .yearFirst: "Year, month, day"
        }
    }
}

extension BankImport.Outcome {
    var title: String {
        switch self {
        case .new: "New"
        case .pending: "Pending"
        case .settles: "No longer pending"
        case .same: "Already entered"
        case .transfer: "Transfer"
        case .alreadyImported: "Already imported"
        case .unreadable: "Left out"
        }
    }
}
