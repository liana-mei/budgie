import BudgieCore
import SwiftUI

/// Shows how a bank's file will be read, and lets you correct it before anything is added.
struct ImportSheet: View {
    @Environment(\.theme) private var theme
    @AppStorage(DateStyle.settingName) private var dates = DateStyle()
    @Binding var form: ImportForm
    let ledger: Ledger
    let save: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Form { options }
                .themedForm()
                .frame(width: theme.scaled(370))
            Divider()
            VStack(spacing: 0) { preview }
        }
        .font(theme.body)
        .foregroundStyle(theme.text)
        .background(theme.page)
        // Large text takes room from the payees instead of pushing the buttons off a small screen.
        .frame(width: min(theme.scaled(1080), 1240), height: min(theme.scaled(500), 620))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { TextButton("Cancel", action: cancel) }
            ToolbarItem(placement: .confirmationAction) { TextButton("Import", action: save).disabled(form.plan?.isEmpty ?? true) }
        }
    }

    // MARK: Options

    @ViewBuilder private var options: some View {
        Section {
            row("Account", [("Choose…", nil)] + form.accounts.map { ($0.name, $0.id) }, $form.account)
        } header: {
            Text("Import \(form.name)")
        }
        Section {
            row("Date", form.columns, $form.layout.date)
            if form.dateOrders.count > 1 { row("Date order", form.dateOrders.map { ($0.title, $0) }, $form.layout.dateOrder) }
            row("Payee", [("None", nil)] + form.columns.map { ($0.title, $0.value) }, $form.layout.payee)
            row("Amounts", [("One column", false), ("Two columns", true)], $form.layout.hasTwoAmounts)
            if form.layout.hasTwoAmounts {
                row("Money out", form.columns, $form.layout.amount)
                row("Money in", form.columns, $form.layout.inflow)
            } else {
                row("Amount", form.columns, $form.layout.amount)
            }
            Toggle("Swap money in and out", isOn: $form.layout.isFlipped).toggleStyle(.switch)
            LabeledContent {
                picker("Pending", [("None", nil)] + form.columns.map { ($0.title, $0.value) }, $form.layout.status)
            } label: {
                HStack(spacing: 6) {
                    Text("Pending")
                    HoverNote(text: "The column that says whether a transaction is pending. Pending ones are shown but left out of the balance until the bank's final version is imported.",
                              isWarning: false)
                }
            }
        } header: {
            Text("Columns")
        }
    }

    private func row<Value: Hashable>(_ name: String, _ options: [(title: String, value: Value)], _ choice: Binding<Value>) -> some View {
        LabeledContent(name) { picker(name, options, choice) }
    }

    private func picker<Value: Hashable>(_ name: String, _ options: [(title: String, value: Value)], _ choice: Binding<Value>) -> some View {
        ThemedPicker(name: name, groups: [.init(options: options)], selection: choice)
    }

    // MARK: Preview

    private static let dateWidth: CGFloat = 90, amountWidth: CGFloat = 90, outcomeWidth: CGFloat = 145

    @ViewBuilder private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !form.summary.isEmpty { Text(form.summary).foregroundStyle(theme.text) }
            ForEach(form.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(theme.moneyOut)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        if let plan = form.plan {
            line("Date", "Payee", "Outflow", "Inflow", "", original: "", isQuiet: true).padding(.bottom, 4)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    // What was left out comes first, so it isn't missed.
                    ForEach(plan.entries.filter { $0.outcome == .unreadable } + plan.entries.filter { $0.outcome != .unreadable }) { entry in
                        let amount = entry.amount
                        line(entry.date.map(dates.text) ?? "", entry.text, amount.map { $0 < .zero ? $0.size : "" } ?? "",
                             amount.map { $0 < .zero ? "" : $0.size } ?? "", entry.outcome.title,
                             original: entry.original, isQuiet: entry.outcome == .alreadyImported || entry.outcome == .unreadable)
                            .frame(height: theme.scaled(24))
                        Divider()
                    }
                }
            }
            .background(theme.page)
        } else {
            Spacer()
        }
    }

    private func line(_ date: String, _ text: String, _ out: String, _ into: String, _ outcome: String, original: String, isQuiet: Bool) -> some View {
        HStack(spacing: 12) {
            Text(date).frame(width: theme.scaled(Self.dateWidth), alignment: .leading)
            Text(text).help(original).frame(maxWidth: .infinity, alignment: .leading)
            Text(out).frame(width: theme.scaled(Self.amountWidth), alignment: .trailing)
            Text(into).frame(width: theme.scaled(Self.amountWidth), alignment: .trailing)
            Text(outcome).frame(width: theme.scaled(Self.outcomeWidth), alignment: .leading)
        }
        .font(theme.ledger)
        .foregroundStyle(isQuiet ? theme.quiet : theme.text)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}
