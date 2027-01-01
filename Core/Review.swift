/// Two transactions that may be the same money. Joining them leaves one.
public struct Match: Identifiable, Hashable, Sendable {
    /// The names are saved in the ledger, so never change them.
    public enum Kind: String, Sendable {
        /// Typed in and then imported.
        case same
        /// The two sides of a transfer, each from its own bank.
        case transfer
        /// A pending transaction that changed too much to be recognised. Only ever joined by hand.
        case pending
    }

    public let kind: Kind
    /// The one that is left.
    public let kept: RecordID<LedgerTransaction>
    /// The one that is taken into it.
    public let absorbed: RecordID<LedgerTransaction>

    public var id: Self { self }
    public func other(than id: RecordID<LedgerTransaction>) -> RecordID<LedgerTransaction> { id == kept ? absorbed : kept }
}

/// A change to what has been reviewed or joined, with every record as it was before, so undoing it is exact.
public struct ReviewChange: Sendable, Redacted {
    let transactions: [(before: LedgerTransaction, after: LedgerTransaction)]
    let rows: [(before: BankRow, after: BankRow)]

    public static let none = ReviewChange(transactions: [], rows: [])
    public var isEmpty: Bool { transactions.isEmpty && rows.isEmpty }
}

extension Ledger {
    /// How many days apart two banks, or you and a bank, can date the same thing.
    static let daysApart = 5
    /// How long a pending transaction can take to reach its final version.
    private static let daysPending = 14

    // MARK: What is waiting

    /// Imported, settled and not approved yet. It counts like any other transaction.
    public var toReview: Set<RecordID<LedgerTransaction>> {
        Set(bankRows.values.lazy.filter { $0.isPosted && !$0.isReviewed }.map(\.transaction).filter { transactions[$0]?.isDeleted == false })
    }

    public func approving(_ ids: Set<RecordID<LedgerTransaction>>) -> ReviewChange {
        ReviewChange(transactions: [], rows: bankRows.values.filter { $0.isPosted && !$0.isReviewed && ids.contains($0.transaction) }.map {
            var new = $0
            new.isReviewed = true
            return ($0, new)
        })
    }

    // MARK: Finding matches

    /// Everything that could be joined to something waiting for review.
    public func possibleMatches() -> [Match] {
        let waiting = toReview.compactMap { transactions[$0] }
        guard !waiting.isEmpty else { return [] }
        let live = Dictionary(grouping: bankRows.values.filter { !$0.isUndone }, by: \.transaction), pending = pendingTransactions
        var found: Set<Match> = []

        /// The account and amount of a transaction that touches only one account.
        func side(_ entry: LedgerTransaction) -> Side? {
            let lines = entry.lines.filter { $0.account != nil }
            guard lines.count == 1, let account = lines[0].account, lines[0].amount != .zero else { return nil }
            return Side(account: account, amount: lines[0].amount)
        }
        /// Nobody has said what it was for, so it could be half of a transfer.
        func isPlain(_ entry: LedgerTransaction) -> Bool {
            entry.lines.count == 2 && entry.lines.contains { $0.category == BudgetCategory.uncategorized.id }
        }

        // Anything whose own side no bank has reported yet, and any plain import.
        let wanted = Set(waiting.compactMap(side))
        var unreported: [Side: [LedgerTransaction]] = [:], halves: [Side: [LedgerTransaction]] = [:]
        for entry in transactions.values where !entry.isDeleted && !pending.contains(entry.id) {
            let rows = live[entry.id] ?? []
            for line in entry.lines {
                guard let account = line.account else { continue }
                let side = Side(account: account, amount: line.amount)
                if wanted.contains(side), !rows.contains(where: { $0.account == account }), !isStartOrMarketChange(entry) { unreported[side, default: []].append(entry) }
            }
            if !rows.isEmpty, isPlain(entry), let side = side(entry), rows.allSatisfy({ $0.account == side.account }) { halves[side, default: []].append(entry) }
        }
        for entry in waiting {
            guard let side = side(entry) else { continue }
            // One that already has its typed twin doesn't get another.
            if live[entry.id]?.contains(where: { $0.joined?.kind == .same }) != true {
                for typed in unreported[side] ?? [] where typed.id != entry.id && isNear(entry, typed) { found.insert(Match(kind: .same, kept: typed.id, absorbed: entry.id)) }
            }
            if isPlain(entry) {
                for account in accounts.values where canTransfer(side.account, account.id) {
                    for half in halves[Side(account: account.id, amount: -side.amount)] ?? [] where isNear(entry, half) {
                        // The side the money left is kept, whichever came first.
                        let (from, to) = side.amount < .zero ? (entry, half) : (half, entry)
                        found.insert(Match(kind: .transfer, kept: from.id, absorbed: to.id))
                    }
                }
            }
        }
        let open = pending.compactMap { transactions[$0] }.filter { !$0.isDeleted }.compactMap { entry in side(entry).map { (entry, $0) } }
        for entry in waiting {
            guard let side = side(entry), !open.isEmpty else { continue }
            for (early, other) in open where other.account == side.account && (other.amount < .zero) == (side.amount < .zero)
                && (0...Self.daysPending).contains(entry.date.number - early.date.number) {
                found.insert(Match(kind: .pending, kept: entry.id, absorbed: early.id))
            }
        }
        return Array(found)
    }

    /// The only match either one has, when at least one of them is new. Anything else is for you to decide, and so is
    /// anything that would hide what you changed.
    func clearMatches(for new: Set<RecordID<LedgerTransaction>>) -> [Match] {
        let all = possibleMatches().filter { $0.kind != .pending }
        let uses = Dictionary(all.flatMap { [($0.kept, 1), ($0.absorbed, 1)] }, uniquingKeysWith: +)
        return all.filter { uses[$0.kept] == 1 && uses[$0.absorbed] == 1 && (new.contains($0.kept) || new.contains($0.absorbed)) && isAsImported($0.absorbed) }
    }

    private func isAsImported(_ id: RecordID<LedgerTransaction>) -> Bool {
        guard let entry = transactions[id] else { return false }
        return entry.memo.isEmpty && hasBanksName(entry) && entry.lines.contains { $0.category == BudgetCategory.uncategorized.id }
    }

    /// You haven't renamed it.
    private func hasBanksName(_ entry: LedgerTransaction) -> Bool { bankRows.values.contains { $0.transaction == entry.id && !$0.isUndone && $0.name == entry.payee } }

    private struct Side: Hashable {
        let account: RecordID<Account>
        let amount: Money
    }

    private func isNear(_ a: LedgerTransaction, _ b: LedgerTransaction) -> Bool { abs(a.date.number - b.date.number) <= Self.daysApart }

    private func isStartOrMarketChange(_ entry: LedgerTransaction) -> Bool {
        entry.lines.contains { $0.category == BudgetCategory.openingBalance.id || $0.category == BudgetCategory.marketChange.id }
    }

    /// Money crossing the edge of the budget needs a category, so that kind is never joined without asking for one.
    private func canTransfer(_ a: RecordID<Account>, _ b: RecordID<Account>) -> Bool {
        guard a != b, let a = accounts[a], let b = accounts[b] else { return false }
        return a.isInBudget == b.isInBudget && !a.isArchived && !b.isArchived
    }

    // MARK: Joining and separating

    public func joining(_ match: Match) throws(LedgerError) -> ReviewChange {
        guard let kept = transactions[match.kept], let absorbed = transactions[match.absorbed], kept.id != absorbed.id,
              !kept.isDeleted, !absorbed.isDeleted else { throw .unknownTransaction }
        var new = kept
        if new.memo.isEmpty { new.memo = absorbed.memo }
        switch match.kind {
        case .same: break
        case .transfer: new = try new.with(lines: (new.lines + absorbed.lines).filter { $0.account != nil })
        case .pending: new = try taking(changesTo: absorbed, into: new)
        }
        var changed = [(absorbed, absorbed.marked(isDeleted: true))]
        if new != kept { changed.append((kept, new)) }
        return ReviewChange(transactions: changed, rows: bankRows.values.filter { $0.transaction == absorbed.id && !$0.isUndone }.map {
            var new = $0
            new.transaction = kept.id
            // One joined earlier still goes back to where it first came from.
            if new.joined == nil { new.joined = .init(from: absorbed.id, kind: match.kind) }
            return ($0, new)
        })
    }

    /// What you did to a pending transaction isn't lost when its final version is a different one.
    private func taking(changesTo early: LedgerTransaction, into final: LedgerTransaction) throws(LedgerError) -> LedgerTransaction {
        var new = final
        if !hasBanksName(early), hasBanksName(final) { new.payee = early.payee }
        let isUnsorted = { (entry: LedgerTransaction) in entry.lines.contains { $0.category == BudgetCategory.uncategorized.id } }
        guard isUnsorted(final), !isUnsorted(early), let own = final.lines.first(where: { $0.account != nil }) else { return new }
        let rest = early.lines.filter { $0.account != own.account }
        // A split has no clear share of a different total.
        if rest.map(\.amount).total() == -own.amount { return try new.with(lines: [own] + rest) }
        return rest.count == 1 ? try new.with(lines: [own, rest[0].with(-own.amount)]) : new
    }

    /// Takes a transaction apart completely, one step for each thing that was joined to it.
    public func separating(everythingIn id: RecordID<LedgerTransaction>) throws(LedgerError) -> [ReviewChange] {
        var ledger = self, changes: [ReviewChange] = []
        while let row = ledger.bankRows.values.first(where: { $0.transaction == id && $0.joined != nil && !$0.isUndone }) {
            changes.append(try ledger.separating(row.id))
            try ledger.apply(changes[changes.count - 1])
        }
        return changes
    }

    /// Takes apart one thing that was joined. Both are as they were, apart from what you changed since.
    public func separating(_ id: RecordID<BankRow>) throws(LedgerError) -> ReviewChange {
        guard let row = bankRows[id], let joined = row.joined, let kept = transactions[row.transaction], let home = transactions[joined.from],
              !kept.isDeleted else { throw .unknownTransaction }
        var changed = [(home, home.marked(isDeleted: false))]
        // Still the transfer that joining made, so the side that stays is a plain import again.
        if joined.kind == .transfer, kept.lines.count == 2, kept.lines.allSatisfy({ $0.account != nil && $0.category == nil }),
           let left = kept.lines.first(where: { $0.account != row.account }), kept.lines.contains(where: { $0.account == row.account }) {
            changed.append((kept, try kept.with(lines: [left, .category(BudgetCategory.uncategorized.id, -left.amount)])))
        }
        return ReviewChange(transactions: changed, rows: bankRows.values.compactMap { old in
            guard old.transaction == kept.id, !old.isUndone else { return nil }
            var new = old
            if old.joined?.from == home.id {
                new.joined = nil
            } else if joined.kind == .pending || old.joined?.kind != .pending || old.account != row.account {
                return nil
            }
            // A pending one joined to it goes along.
            new.transaction = home.id
            return (old, new)
        })
    }
}

extension LedgerTransaction {
    fileprivate func marked(isDeleted: Bool) -> Self {
        var new = self
        new.isDeleted = isDeleted
        return new
    }

    fileprivate func with(lines: [Line]) throws(LedgerError) -> Self {
        try Self(id: id, date: date, payee: payee, memo: memo, lines: lines, enteredAt: enteredAt, isDeleted: isDeleted)
    }
}

extension Line {
    fileprivate func with(_ amount: Money) -> Line {
        switch self {
        case .account(let id, _): .account(id, amount)
        case .category(let id, _): .category(id, amount)
        case .both(let account, let category, _): .both(account, category, amount)
        }
    }
}
