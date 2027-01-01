import Foundation

/// One transaction from a bank's file, kept as the bank wrote it and apart from your edits.
public struct BankRow: Identifiable, Hashable, Sendable, Redacted {
    /// Made from the account and what the row says, so the same row always gets the same one.
    public let id: RecordID<BankRow>
    public let account: RecordID<Account>
    public internal(set) var transaction: RecordID<LedgerTransaction>
    public let date: CalendarDay
    public let payee: String
    public let amount: Money
    public let isPending: Bool
    /// The whole row, unchanged.
    public let cells: [String]
    /// What the import called the payee. If the transaction says something else, you renamed it.
    public internal(set) var name: String
    public let file: RecordID<ImportedFile>?
    /// Everything imported together has the same time.
    public let importedAt: Date
    /// The import was undone. The row can be imported again.
    public internal(set) var isUndone: Bool
    /// You approved the transaction after this came in. Only matters once it is settled.
    public internal(set) var isReviewed: Bool
    /// Set while its transaction is joined to another one.
    public internal(set) var joined: Joined?

    /// Where a row goes back to when what was joined is separated.
    public struct Joined: Hashable, Sendable {
        public let from: RecordID<LedgerTransaction>
        public let kind: Match.Kind

        public init(from: RecordID<LedgerTransaction>, kind: Match.Kind) {
            self.from = from
            self.kind = kind
        }
    }

    var isPosted: Bool { !isPending && !isUndone }

    public init(id: RecordID<BankRow>, account: RecordID<Account>, transaction: RecordID<LedgerTransaction>, date: CalendarDay, payee: String,
                amount: Money, isPending: Bool, cells: [String], name: String? = nil, file: RecordID<ImportedFile>? = nil,
                importedAt: Date, isUndone: Bool = false, isReviewed: Bool = false, joined: Joined? = nil) {
        self.id = id
        self.account = account
        self.transaction = transaction
        self.date = date
        self.payee = payee
        self.amount = amount
        self.isPending = isPending
        self.cells = cells
        self.name = name ?? payee
        self.file = file
        // Rounded, so it is the same after being saved and loaded.
        self.importedAt = Date(timeIntervalSince1970: (importedAt.timeIntervalSince1970 * 1000).rounded() / 1000)
        self.isUndone = isUndone
        self.isReviewed = isReviewed
        self.joined = joined
    }
}

/// What importing a file would do. Nothing changes until the ledger is given it.
public struct BankImport: Sendable, Redacted {
    public enum Outcome: Sendable {
        case new
        /// Shown as upcoming, and left out of every balance until the bank settles it.
        case pending
        /// Takes the place of a pending transaction already in the ledger.
        case settles
        /// You already typed it in, so the two are joined.
        case same
        /// The other side of something already imported into another account.
        case transfer
        case alreadyImported
        /// It has no date or no clear amount.
        case unreadable
    }

    /// A row of the file, in the file's order.
    public struct Entry: Identifiable, Sendable, Redacted {
        public let id: Int
        public let outcome: Outcome
        /// Nil if it can't be read.
        public let date: CalendarDay?
        public let amount: Money?
        /// What the payee will be called, or the whole row if it can't be read.
        public let text: String
        /// The same as the bank wrote it.
        public let original: String
    }

    public let account: RecordID<Account>
    public let layout: BankLayout
    public let source: ImportedFile
    public private(set) var entries: [Entry] = []
    private(set) var rows: [BankRow] = []
    private(set) var added: [LedgerTransaction] = []
    /// Pending transactions, before and after they are settled.
    private(set) var settled: [(before: LedgerTransaction, after: LedgerTransaction)] = []

    /// Clear matches with what was already there, in order.
    private(set) var joins: [(match: Match, change: ReviewChange)] = []

    /// The transactions it adds, and the earlier ones it settles or joins.
    public var addedIDs: Set<RecordID<LedgerTransaction>> { Set(added.map(\.id)).subtracting(joins.map(\.match.absorbed)) }
    public var changedIDs: Set<RecordID<LedgerTransaction>> {
        Set(settled.map(\.after.id)).subtracting(joins.map(\.match.absorbed)).union(joins.map(\.match.kept)).subtracting(added.map(\.id))
    }

    /// Nothing would change that anyone can see.
    public var isEmpty: Bool { added.isEmpty && settled.isEmpty }
    public func count(_ outcome: Outcome) -> Int { entries.count { $0.outcome == outcome } }

    /// How many new transactions come before the account's opening balance, which already includes them.
    public func countBeforeOpening(in ledger: Ledger) -> Int {
        let opening = ledger.activeTransactions(for: account).first { $0.lines.contains { $0.category == BudgetCategory.openingBalance.id } }
        guard let opening else { return 0 }
        return entries.count { ($0.outcome == .new || $0.outcome == .transfer) && $0.date.map { $0 < opening.date } == true }
    }

    /// `names` only saves making them again. `makeID` turns what a row says into an ID nobody can work back from.
    public init(_ file: BankFile, _ layout: BankLayout, named name: String = "", into account: RecordID<Account>, of ledger: Ledger,
                names: PayeeNames? = nil, at now: Date, makeID: (String) -> UUID) throws(LedgerError) {
        self.account = account
        self.layout = layout
        // The same name and headings are one record, on every device. When each row came in is kept with the row.
        source = ImportedFile(id: .init(makeID((["file", name] + file.headings).joined(separator: "\n"))), name: name, headings: file.headings)
        let names = names ?? PayeeNames(ledger)

        // Two real purchases can look exactly alike, so the second one in a file counts as number 2. Another file with
        // both has the same two numbers, and both are recognised.
        typealias Read = (row: Int, id: RecordID<BankRow>, date: CalendarDay, payee: String, amount: Money, isPending: Bool)
        var read: [Read] = [], repeats: [String: Int] = [:]
        for (index, row) in file.rows.enumerated() {
            guard let found = layout.read(row) else { continue }
            let text = [account.uuid.uuidString, found.date.text, String(found.amount.cents), found.isPending ? "pending" : "posted", found.payee]
                .joined(separator: "\n")
            repeats[text, default: 0] += 1
            read.append((index, .init(makeID("\(repeats[text, default: 1])\n\(text)")), found.date, found.payee, found.amount, found.isPending))
        }

        let inFile = Set(read.map(\.id))
        let fresh = read.filter { ledger.bankRows[$0.id]?.isUndone ?? true }
        let freshPosted = fresh.filter { !$0.isPending }, freshPending = fresh.filter(\.isPending)
        let live = ledger.bankRows.values.filter { $0.account == account && !$0.isUndone }
        // A pending row that is still in the file hasn't been settled by anything in it.
        let earlier = live.filter { !inFile.contains($0.id) }
        func side(_ row: Read) -> Side { Side(id: row.id.uuid, date: row.date, payee: row.payee, amount: row.amount) }

        // Compared with the amount as it is now, in case you corrected it for a tip.
        let waiting = ledger.pendingTransactions
        let open = earlier.filter { $0.isPending && waiting.contains($0.transaction) }.compactMap { row -> Side? in
            guard let now = ledger.transactions[row.transaction], !now.isDeleted, let line = now.lines.first(where: { $0.account == account }) else { return nil }
            return Side(id: row.id.uuid, date: row.date, payee: row.payee, amount: line.amount)
        }
        let settling = Self.pairs(posted: freshPosted.map(side), pending: open)
        // An older file can still list as pending what a newer one already settled. Each posted row covers only one.
        let covered = Set(live.filter(\.isPending).map(\.transaction))
        let posted = earlier.filter { !$0.isPending && !covered.contains($0.transaction) }
            .map { Side(id: $0.id.uuid, date: $0.date, payee: $0.payee, amount: $0.amount) }
        let covering = Dictionary(uniqueKeysWithValues: Self.pairs(posted: posted, pending: freshPending.map(side)).map { ($1, $0) })

        var outcomes = Dictionary(uniqueKeysWithValues: read.map { ($0.row, Outcome.alreadyImported) })
        for row in fresh {
            var transaction = RecordID<LedgerTransaction>(row.id.uuid), name = names.name(for: row.payee)
            if let match = settling[row.id.uuid].flatMap({ ledger.bankRows[.init($0)] }), let before = ledger.transactions[match.transaction] {
                transaction = before.id
                // Your own changes stay.
                var after = before
                if before.date == match.date { after.date = row.date }
                // The earlier name stays on record if you changed it, so it still counts as your change.
                if before.payee == match.name { after.payee = name } else { name = match.name }
                settled.append((before, after))
                outcomes[row.row] = .settles
            } else if let match = covering[row.id.uuid].flatMap({ ledger.bankRows[.init($0)] }) {
                // Kept with the transaction it became, so it is recognised from now on.
                transaction = match.transaction
                name = match.name
            } else {
                added.append(try LedgerTransaction(id: transaction, date: row.date, payee: name, account: account,
                                                   splits: [Split(BudgetCategory.uncategorized.id, -row.amount)]))
                outcomes[row.row] = row.isPending ? .pending : .new
            }
            rows.append(BankRow(id: row.id, account: account, transaction: transaction, date: row.date, payee: row.payee,
                                amount: row.amount, isPending: row.isPending, cells: file.rows[row.row],
                                name: name, file: source.id, importedAt: now))
        }

        var after = ledger
        try after.place(self)
        for match in after.clearMatches(for: Set(rows.filter { !$0.isPending }.map(\.transaction))) {
            let change = try after.joining(match)
            try after.apply(change)
            joins.append((match, change))
        }
        let joined = Dictionary(joins.flatMap { [($0.match.kept, $0.match.kind), ($0.match.absorbed, $0.match.kind)] }) { first, _ in first }
        for row in fresh where outcomes[row.row] == .new {
            if let kind = joined[.init(row.id.uuid)] { outcomes[row.row] = kind == .transfer ? .transfer : .same }
        }

        let readable = Dictionary(uniqueKeysWithValues: read.map { ($0.row, $0) })
        entries = file.rows.indices.map { index in
            let row = readable[index]
            let original = row?.payee ?? file.rows[index].filter { !$0.isEmpty }.joined(separator: " · ")
            return Entry(id: index, outcome: outcomes[index] ?? .unreadable, date: row?.date, amount: row?.amount,
                         text: row == nil ? original : names.name(for: original), original: original)
        }
    }

    /// A posted or pending row, for pairing them up.
    private struct Side {
        let id: UUID
        let date: CalendarDay
        let payee: String
        let amount: Money
    }

    /// Which pending row each posted one is surely the final version of. The order they come in makes no difference.
    /// The closest payees are paired first. Among those, ones on the same day come first, then the oldest with the oldest.
    private static func pairs(posted: [Side], pending: [Side]) -> [UUID: UUID] {
        func inOrder(_ sides: [Side]) -> [Side] { sides.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) } }
        let posted = inOrder(posted)
        var pairs: [UUID: UUID] = [:]
        // Grouped by amount, so a long list of each stays quick.
        var left = Dictionary(grouping: inOrder(pending), by: \.amount)
        for likeness in Likeness.allCases {
            for onlySameDay in [true, false] {
                for row in posted where pairs[row.id] == nil {
                    guard let match = left[row.amount]?.firstIndex(where: {
                        isInTime(row, $0) && (!onlySameDay || $0.date == row.date) && Likeness(row.payee, $0.payee) == likeness
                    }) else { continue }
                    pairs[row.id] = left[row.amount]?.remove(at: match).id
                }
            }
        }
        return pairs
    }

    /// How alike two payees are.
    private enum Likeness: CaseIterable {
        case sameText
        /// Only the digits and symbols differ.
        case sameLetters
        /// One is the start of the other, because banks often add a city later.
        case sameStart

        init?(_ first: String, _ second: String) {
            func letters(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "pending", with: "").filter(\.isLetter) }
            let (a, b) = (letters(first), letters(second))
            if first == second, !first.isEmpty { self = .sameText }
            else if min(a.count, b.count) < 3 { return nil }
            else if a == b { self = .sameLetters }
            else if a.hasPrefix(b) || b.hasPrefix(a) { self = .sameStart }
            else { return nil }
        }
    }

    /// Settling takes up to a week.
    private static func isInTime(_ posted: Side, _ pending: Side) -> Bool { (0...7).contains(posted.date.number - pending.date.number) }
}

extension CalendarDay {
    /// Counts days, so two dates can be subtracted.
    var number: Int {
        // Years start in March here, so a leap day comes last.
        let (y, m) = month > 2 ? (year, month - 3) : (year - 1, month + 9)
        return y * 365 + y / 4 - y / 100 + y / 400 + (m * 153 + 2) / 5 + day
    }
}
