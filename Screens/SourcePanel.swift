import BudgieCore
import SwiftUI

/// The right-hand panel that shows where a transaction came from, with everything the bank said.
struct SourcePanel: View {
    @Environment(\.theme) private var theme
    @AppStorage(DateStyle.settingName) private var dates = DateStyle()
    @AppStorage(ClockTime.settingName) private var uses24Hours = ClockTime.macUses24Hours
    let source: TransactionSource
    let separate: (RecordID<BankRow>) -> Void
    let close: () -> Void

    var body: some View {
        PanelFrame(title: "Source", problem: nil, close: close) {
            if source.records.isEmpty {
                value("Payee", source.payee)
                value("Entered manually", source.enteredAt.map(moment) ?? "Date not recorded")
            }
            if !source.records.isEmpty, let entered = source.enteredAt {
                value("Entered manually", moment(entered))
                Divider()
            }
            ForEach(source.records) { record in
                if record.id != source.records.first?.id { Divider() }
                if source.records.count > 1 { Text(title(record)).accessibilityAddTraits(.isHeader) }
                value("File", record.file?.name ?? "Name not recorded")
                value("Imported", moment(record.row.importedAt))
                if record.row.joined != nil { TextButton("Separate") { separate(record.id) } }
                PanelLine(title: "Original data") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(record.cells.enumerated()), id: \.offset) { _, cell in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cell.title).foregroundStyle(theme.quiet)
                                text(cell.text.isEmpty ? "–" : cell.text)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    /// The two sides of a transfer come from two banks.
    private func title(_ record: TransactionSource.Record) -> String {
        let isTransfer = Set(source.records.map(\.row.account)).count > 1, when = record.row.isPending ? "While pending" : "Final version"
        return isTransfer ? record.account + (record.row.isPending ? ", while pending" : "") : when
    }

    private func moment(_ date: Date) -> String { ClockTime.moment(date, dates: dates, uses24Hours: uses24Hours) }

    private func value(_ title: String, _ content: String) -> some View {
        PanelLine(title: title) { text(content) }.accessibilityElement(children: .combine)
    }

    private func text(_ content: String) -> some View {
        Text(content).font(theme.ledger).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
