import BudgieCore
import SwiftUI

struct AccountSheet: View {
    @Environment(\.theme) private var theme
    @Binding var form: AccountForm
    let save: () -> Void
    let cancel: () -> Void

    var body: some View {
        Form {
            Section {
                switch form.purpose {
                case .add:
                    TextField("Name", text: $form.name)
                    kinds
                    TextField(form.isOwed ? "What you owe" : "Opening balance", text: $form.amount, prompt: Text("0.00"))
                    TextField("Start date", text: $form.date)
                case .edit:
                    TextField("Name", text: $form.name)
                    LabeledContent("Type", value: form.kind.title)
                    Toggle("Archived", isOn: $form.isArchived)
                case .updateBalance:
                    TextField(form.isOwed ? "What you owe now" : "Balance now", text: $form.amount, prompt: Text("0.00"))
                    TextField("Date", text: $form.date)
                }
            } header: {
                Text(title)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let problem = form.problem {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(theme.moneyOut)
                    }
                    Text(hint).foregroundStyle(theme.quiet)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .font(theme.body)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
            ToolbarItem(placement: .confirmationAction) { Button(form.purpose == .add ? "Add" : "Save", action: save) }
        }
    }

    private var kinds: some View {
        Picker("Type", selection: $form.kind) {
            ForEach([("Cash", Account.Group.cash), ("Credit", .credit), ("Tracking", .tracking)], id: \.0) { name, group in
                Section(name) {
                    ForEach(Account.Kind.allCases.filter { $0.group == group }, id: \.self) { Text($0.title) }
                }
            }
        }
    }

    private var title: String {
        switch form.purpose {
        case .add: "New Account"
        case .edit: "Edit Account"
        case .updateBalance: "Update Balance"
        }
    }

    private var hint: String {
        switch form.purpose {
        case .add:
            (form.kind.group == .tracking ? "Tracking accounts count toward net worth, not the monthly budget. " : "")
                + "The type can't be changed later."
        case .edit: "An archived account keeps its transactions and still counts toward net worth. New transactions can't use it."
        case .updateBalance: "The difference is recorded as a market change."
        }
    }
}
