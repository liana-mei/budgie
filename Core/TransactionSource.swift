import Foundation

/// The name and headings of a file that was imported.
public struct ImportedFile: Identifiable, Hashable, Sendable, Redacted {
    public let id: RecordID<ImportedFile>
    public let name: String
    /// Empty if the file didn't name its columns.
    public let headings: [String]

    public init(id: RecordID<ImportedFile>, name: String, headings: [String]) {
        self.id = id
        self.name = name
        self.headings = headings
    }
}

/// Where a transaction came from, with everything the bank said.
public struct TransactionSource: Identifiable, Equatable, Sendable, Redacted {
    public struct Record: Identifiable, Equatable, Sendable, Redacted {
        public let row: BankRow
        /// Nil for anything imported before file names were kept.
        public let file: ImportedFile?
        public let account: String

        public var id: RecordID<BankRow> { row.id }

        /// Every column with its heading, as the bank wrote it. A column with neither is left out.
        public var cells: [(title: String, text: String)] {
            let headings = file?.headings ?? []
            return (0..<max(headings.count, row.cells.count)).compactMap { index in
                let title = headings.indices.contains(index) ? headings[index] : "", text = row.cells.indices.contains(index) ? row.cells[index] : ""
                return title.isEmpty && text.isEmpty ? nil : (title.isEmpty ? "Column \(index + 1)" : title, text)
            }
        }
    }

    public let id: RecordID<LedgerTransaction>
    public let payee: String
    /// Nil if nobody typed it, or if that was before this was kept.
    public let enteredAt: Date?
    /// The final version comes before the pending one. Empty if it was only typed.
    public let records: [Record]
}

extension Ledger {
    /// Each imported transaction's rows, the final version before the pending one. Never an empty list.
    /// The far side of a transfer is left out, because the payee comes from the side that was kept.
    var importedRows: [RecordID<LedgerTransaction>: [BankRow]] {
        Dictionary(grouping: bankRows.values.filter { !$0.isUndone && $0.joined?.kind != .transfer }, by: \.transaction).mapValues(Self.inOrder)
    }

    private static func inOrder(_ rows: [BankRow]) -> [BankRow] {
        rows.sorted { ($0.isPending ? 1 : 0, $0.importedAt, $0.id.uuid.uuidString) < ($1.isPending ? 1 : 0, $1.importedAt, $1.id.uuid.uuidString) }
    }

    /// Nil once the transaction is deleted.
    public func source(of id: RecordID<LedgerTransaction>) -> TransactionSource? {
        guard let entry = transactions[id], !entry.isDeleted else { return nil }
        let rows = Self.inOrder(bankRows.values.filter { $0.transaction == id && !$0.isUndone })
        return TransactionSource(id: id, payee: entry.payee, enteredAt: entry.enteredAt,
                                 records: rows.map { row in .init(row: row, file: row.file.flatMap { importedFiles[$0] }, account: accounts[row.account]?.name ?? "") })
    }
}
