import BudgieCore
import BudgieStorage
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The saved fake ledger, flattened into rows, plus the backup and export actions.
@MainActor
final class FakeLedgerModel: ObservableObject {
    struct AccountRow: Identifiable {
        let id: RecordID<Account>
        let name: String
        let balance: Money
    }

    /// One account's side of one transaction, so a transfer shows as two rows.
    struct Row: Identifiable {
        struct ID: Hashable {
            let transaction: RecordID<LedgerTransaction>
            let account: RecordID<Account>
        }
        let id: ID
        let date: String
        let account: String
        let payee: String
        let category: String
        let amount: Money
    }

    struct BackupRow: Identifiable {
        let backup: Backup
        let madeAt: Date?

        var id: String { backup.id }
        /// Such as "Dec 31, 2001 at 4:52 PM", in the Mac's own style.
        var when: String { madeAt?.formatted(date: .abbreviated, time: .shortened) ?? backup.day }
    }

    /// What the main area shows.
    enum Screen: Hashable {
        case transactions, settings
    }

    enum PassphraseUse: Identifiable {
        case export(URL)
        case restore(Data)

        var id: Bool { isExport }
        var isExport: Bool { if case .export = self { true } else { false } }
    }

    @Published private(set) var accounts: [AccountRow] = []
    @Published private(set) var rows: [Row] = []
    @Published private(set) var netWorth = Money.zero
    @Published private(set) var backups: [BackupRow] = []
    /// Set when the saved ledger can't be opened. Only restoring a backup is possible then.
    @Published private(set) var openingProblem: StorageError?

    @Published var screen = Screen.transactions
    @Published var askingPassphrase: PassphraseUse?
    @Published var passphrase = ""
    @Published var repeated = ""
    @Published var backupToRestore: BackupRow?
    @Published var notice: String?
    /// The last export, so the message can offer to show it.
    @Published var exported: URL?

    private let folder: URL
    private let appID: String
    private var store: LedgerStore?

    init(folder: URL, appID: String) {
        self.folder = folder
        self.appID = appID
        do {
            let store = try LedgerStore(folder: folder, appID: appID)
            self.store = store
            if store.ledger == Ledger() {
                let fake = try FakeDataGenerator(seed: 1).year()
                try store.change { $0 = fake }
            }
        } catch {
            openingProblem = error as? StorageError ?? .cannotSave
        }
        refresh()
    }

    func addPurchase() {
        attempt {
            guard let store,
                  let account = store.ledger.accounts.values.first(where: { $0.kind == .creditCard }),
                  let category = store.ledger.categories.values.filter({ $0.kind == .spending }).min(by: { $0.name < $1.name })
            else { return }
            try store.change {
                try $0.add(LedgerTransaction(date: CalendarDay(year: 2001, month: 12, day: 31)!, payee: "Fake New Purchase",
                                             account: account.id, splits: [Split(category.id, Money(cents: .random(in: 100...9_999)))],
                                             enteredAt: .now))
            }
        }
    }

    // MARK: Backup and export

    /// What happens to the data that is there now, which differs when it is damaged.
    var restoreWarning: String {
        store != nil ? "This replaces what's here now. The current data is backed up first."
            : "This starts again from the copy you chose. The damaged file is kept, but it isn't in the list of backups."
    }

    func restore(_ source: LedgerStore.Source) {
        let recovering = store == nil
        attempt(recovering ? "Recovered. The damaged file was kept, but it isn't in the list of backups."
            : "Restored. The data from before is in the list of backups.") {
            if let store {
                switch source {
                case .backup(let backup): try store.restore(backup)
                case .export(let file, let passphrase): try store.restore(export: file, passphrase: passphrase)
                }
            } else {
                store = try LedgerStore.recover(from: source, folder: folder, appID: appID)
                openingProblem = nil
            }
        }
    }

    /// Asks where to save first, from the menu, so nothing else is on screen to get in the way.
    func chooseWhereToExport() {
        // Opens the window full size, with the sidebar and folders. Otherwise macOS shows only a short list of places.
        UserDefaults.standard.register(defaults: [
            "NSNavPanelExpandedStateForSaveMode": true, "NSNavPanelExpandedStateForSaveMode2": true,
        ])
        let panel = NSSavePanel()
        panel.title = "Encrypted Export"
        panel.message = "Choose where to save the encrypted export. You'll set its passphrase next."
        panel.prompt = "Continue"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = Self.exportType
        panel.nameFieldStringValue = EncryptedExport.fileName(ledger: "Fake Ledger")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ask(.export(url))
    }

    func showExport() {
        if let exported { NSWorkspace.shared.activateFileViewerSelecting([exported]) }
        exported = nil
    }

    func chooseExportToRestore() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.exportType
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exported = nil
        guard let file = try? Data(contentsOf: url) else { return notice = StorageError.cannotReadFile.message }
        ask(.restore(file))
    }

    func ask(_ use: PassphraseUse) {
        passphrase = ""
        repeated = ""
        askingPassphrase = use
    }

    func passphraseEntered() {
        guard let use = askingPassphrase else { return }
        let typed = passphrase
        stopAsking()
        switch use {
        case .export(let url): export(typed, to: url)
        case .restore(let file): restore(.export(file, passphrase: typed))
        }
    }

    func stopAsking() {
        passphrase = ""
        repeated = ""
        askingPassphrase = nil
    }

    private func export(_ passphrase: String, to url: URL) {
        attempt {
            guard let file = try store?.export(passphrase: passphrase) else { return }
            guard (try? file.write(to: url, options: .atomic)) != nil, (try? Data(contentsOf: url)) == file else {
                throw StorageError.cannotSave
            }
            exported = url
            let folder = FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)
            notice = "Saved “\(url.lastPathComponent)” in “\(folder)”. Without the passphrase, nobody can open it, including you."
        }
    }

    private static let exportType = [UTType(filenameExtension: EncryptedExport.fileExtension)].compactMap { $0 }

    private func attempt(_ success: String? = nil, _ work: () throws -> Void) {
        // An earlier export must not offer itself beside this message.
        exported = nil
        do {
            try work()
            if let success { notice = success }
        } catch {
            notice = (error as? StorageError)?.message ?? (error as? LedgerError)?.message ?? StorageError.cannotSave.message
        }
        refresh()
    }

    private func refresh() {
        backups = LedgerStore.backups(in: folder)
            .map { BackupRow(backup: $0, madeAt: $0.madeAt) }
            .sorted { ($0.madeAt ?? .distantPast) > ($1.madeAt ?? .distantPast) }
        // Added to any other message, never in place of it.
        if let problem = store?.backupProblem { notice = [notice, problem.message].compactMap { $0 }.joined(separator: "\n\n") }
        guard let ledger = store?.ledger else { return }
        let balances = ledger.balances()
        accounts = ledger.accounts.values
            .sorted { $0.name < $1.name }
            .map { AccountRow(id: $0.id, name: $0.name, balance: balances[$0.id] ?? .zero) }
        netWorth = ledger.netWorth()
        rows = ledger.activeTransactions().reversed().flatMap { transaction in
            let names = transaction.lines.compactMap { $0.category.flatMap { ledger.categories[$0]?.name } }
            return transaction.lines.compactMap { line in
                line.account.map { account in
                    Row(id: .init(transaction: transaction.id, account: account),
                        date: transaction.date.text,
                        account: ledger.accounts[account]?.name ?? "",
                        payee: transaction.payee,
                        category: names.isEmpty ? "Transfer" : names.joined(separator: ", "),
                        amount: line.amount)
                }
            }
        }
    }
}
