import BudgieCore
import BudgieStorage
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The saved ledger, ready for the screens, plus the backup and export actions. Both apps can use it.
@MainActor
final class LedgerModel: ObservableObject {
    struct BackupRow: Identifiable {
        let backup: Backup
        let madeAt: Date?

        var id: String { backup.id }
        let dates: DateStyle
        let uses24Hours: Bool

        /// Such as "2001-12-31 at 4:52 PM", with the date and time as chosen in Settings.
        var when: String {
            guard let madeAt else { return CalendarDay(backup.day).map(dates.text) ?? backup.day }
            return ClockTime.moment(madeAt, dates: dates, uses24Hours: uses24Hours)
        }
    }

    enum PassphraseUse: Identifiable {
        case export(URL)
        case restore(Data)
        /// The recovery code, when this Mac can't unlock the ledger.
        case unlock

        var id: String {
            switch self {
            case .export: "export"
            case .restore: "restore"
            case .unlock: "unlock"
            }
        }
    }

    /// The saved ledger as the screens show it.
    @Published private(set) var ledger = Ledger()
    @Published private(set) var groups: [AccountGroup] = []
    @Published private(set) var rows: [RegisterRow] = []
    /// In the whole register on screen, before searching.
    @Published private(set) var longestAmounts = LongestAmounts()
    @Published private(set) var netWorth = Money.zero
    /// How many imported transactions are waiting to be approved.
    @Published private(set) var reviewCount = 0
    /// What each of them could be joined to.
    @Published private(set) var matches: [RecordID<LedgerTransaction>: [MatchChoice]] = [:]
    /// Read from the disk only while something shows it.
    @Published private(set) var backups: [BackupRow] = []
    /// Set when the saved ledger can't be opened. Only restoring a backup is possible then.
    @Published private(set) var openingProblem: StorageError?

    /// What was just imported, while it is being pointed out.
    @Published private(set) var arrival: Arrival?

    @Published private(set) var screen = Screen.allTransactions {
        didSet {
            guard screen != oldValue else { return }
            endArrival()
            search = ""
            chartPart = nil
            editor.select(nil)
            editor.closeSource()
            loadRegister()
            loadBackups()
            if screen == .budget { budgetEditor.refresh() }
            if screen == .charts { chartViewer.refresh() }
        }
    }
    /// The part of a chart whose transactions are listed, in place of all of them.
    @Published private(set) var chartPart: ChartPart?
    /// Puts the cursor in the search box.
    @Published var wantsSearch = false
    @Published var search = "" {
        didSet { if search != oldValue { searchChanged() } }
    }
    @Published var accountForm: AccountForm?
    @Published var importForm: ImportForm?
    @Published var askingPassphrase: PassphraseUse?
    @Published var passphrase = ""
    @Published var repeated = ""
    @Published var backupToRestore: BackupRow?
    /// Set while asking first.
    @Published var isResettingBudget = false
    @Published var isStartingOver = false
    @Published var notice: String? {
        // One thing at a time: a code waits until the message before it is closed.
        didSet { if notice == nil, oldValue != nil { Task { showCodeIfNeeded() } } }
    }
    /// A new code on screen. It only starts to work once it has been kept.
    @Published private(set) var recoveryCode: RecoveryCode?
    @Published private(set) var hasRecoveryCode = false
    /// The last export, so the message can offer to show it.
    @Published var exported: URL?

    private(set) lazy var editor = RegisterEditor(
        ledger: { [weak self] in self?.ledger ?? Ledger() },
        save: { [weak self] in try self?.save($0) },
        columns: { UserDefaults.standard.string(forKey: AmountColumns.settingName).flatMap(AmountColumns.init) ?? .outAndIn },
        hidden: { showsAccount in
            (UserDefaults.standard.string(forKey: ColumnChoices.settingName).flatMap(ColumnChoices.init) ?? ColumnChoices())[showsAccount: showsAccount]
        },
        dates: { [weak self] in self?.dates ?? DateStyle() },
        today: { .today() },
        report: { [weak self] in self?.notice = $0 })

    private(set) lazy var categoryEditor = CategoryEditor(
        ledger: { [weak self] in self?.ledger ?? Ledger() },
        save: { [weak self] in try self?.save($0) },
        record: { [weak self] in self?.editor.canUndo($0) })

    private(set) lazy var budgetEditor = BudgetEditor(
        ledger: { [weak self] in self?.ledger ?? Ledger() },
        save: { [weak self] in try self?.save($0) },
        record: { [weak self] in self?.editor.canUndo($0) },
        begin: { [weak self] in try self?.startBudget() },
        today: { .today() })

    private(set) lazy var chartViewer = ChartViewer(
        ledger: { [weak self] in self?.ledger ?? Ledger() },
        palette: { (UserDefaults.standard.string(forKey: CategoryPalette.settingName).flatMap(CategoryPalette.init) ?? CategoryPalette()).choices },
        today: { .today() },
        list: { [weak self] in self?.list($0) })

    private var uses24Hours: Bool { UserDefaults.standard.object(forKey: ClockTime.settingName) as? Bool ?? ClockTime.macUses24Hours }
    private var dates: DateStyle { UserDefaults.standard.string(forKey: DateStyle.settingName).flatMap(DateStyle.init) ?? DateStyle() }

    private let folder: URL
    private let appID: String
    private let ledgerName: String
    private let keeper: any KeyKeeper
    private let importMessage: String
    private let first: (() throws -> Ledger)?
    /// Asked for again the next time the app opens.
    private var isCodePutOff = false
    private var store: LedgerStore?
    /// Every row of the register on screen, before searching.
    private var register: [RegisterRow] = [] {
        didSet {
            prepared = nil
            longestAmounts = LongestAmounts(register)
        }
    }
    /// The same rows, ready to search. Made when a search starts.
    private var prepared: RegisterSearch?
    private var searching: Task<Void, Never>?
    private var arriving: Task<Void, Never>?

    /// `ledgerName` starts the suggested name of an export. `importMessage` shows above the list of files to import. `first` fills a ledger that has nothing in it yet.
    init(folder: URL, appID: String, ledgerName: String, keeper: any KeyKeeper = SecurityChip(), importMessage: String = "",
         startingWith first: (() throws -> Ledger)? = nil) {
        self.folder = folder
        self.appID = appID
        self.ledgerName = ledgerName
        self.keeper = keeper
        self.importMessage = importMessage
        self.first = first
        do {
            let store = try LedgerStore(folder: folder, appID: appID, keeper: keeper)
            self.store = store
            if let first, store.ledger == Ledger() {
                let new = try first()
                try store.change { $0 = new }
            }
        } catch {
            openingProblem = error as? StorageError ?? .cannotSave
        }
        refresh()
        showCodeIfNeeded()
    }

    /// Goes there unless a half-typed row needs fixing first.
    func go(to new: Screen) {
        if editor.leave(), categoryEditor.leave(), budgetEditor.leave() { screen = new }
    }

    /// Stays on the tab that is open, if one is.
    func openSettings() {
        if !screen.isInSettings { go(to: .settings(.display)) }
    }

    /// A form is open, so nothing else may start until it is finished.
    var isAsking: Bool { accountForm != nil || importForm != nil || askingPassphrase != nil || recoveryCode != nil || budgetEditor.confirming != nil }

    func newTransaction() {
        guard !isAsking else { return }
        guard showRegister() else { return }
        search = ""
        showEverything()
        editor.beginNew()
    }

    func find() {
        if !isAsking, showRegister() { wantsSearch = true }
    }

    /// Stays in the account that is open, if one is.
    private func showRegister() -> Bool {
        if !screen.isRegister { go(to: .allTransactions) }
        return screen.isRegister
    }

    private func save(_ change: (inout Ledger) throws -> Void) throws {
        guard let store else { throw StorageError.cannotSave }
        defer { refresh() }
        try store.change(change)
    }

    // MARK: Accounts. Each form waits for a half-typed row to be finished or fixed.

    func addAccount() {
        if !isAsking, editor.leave() { accountForm = AccountForm(today: .today(), dates: dates) }
    }

    func editAccount(_ id: RecordID<Account>) {
        guard !isAsking, editor.leave(), let account = ledger.accounts[id] else { return }
        accountForm = AccountForm(editing: account, today: .today(), dates: dates)
    }

    func updateBalance(_ id: RecordID<Account>) {
        guard !isAsking, editor.leave(), let account = ledger.accounts[id] else { return }
        accountForm = AccountForm(updatingBalanceOf: account, today: .today(), dates: dates)
    }

    func canUpdateBalance(_ id: RecordID<Account>) -> Bool {
        ledger.accounts[id].map { !$0.isInBudget && !$0.isArchived } ?? false
    }

    func saveAccount() {
        guard let form = accountForm else { return }
        let before = Set(ledger.accounts.keys)
        var step: LedgerStep?
        do {
            try save { step = try form.apply(to: &$0, today: .today(), enteredAt: .now) }
        } catch {
            accountForm?.problem = (error as? AccountForm.Problem)?.message ?? RegisterEditor.message(error)
            return
        }
        accountForm = nil
        if let step { editor.canUndo(step) }
        // A new account opens, ready for its first transaction.
        if let new = ledger.accounts.keys.first(where: { !before.contains($0) }) { go(to: .account(new)) }
    }

    // MARK: Budget

    /// Starts again from this month.
    func resetBudget() {
        let old = ledger, month = BudgetMonth(.today())
        do {
            // With no budget yet there is nothing to clear, and nothing to go back to.
            guard old.budgetStart != nil else { return try startBudget() }
            try save { $0.resetBudget(from: month) }
        } catch { return notice = RegisterEditor.message(error) }
        editor.canUndo(LedgerStep(name: "Reset Budget") { try $0.restoreBudget(of: old) } redo: { $0.resetBudget(from: month) })
    }

    private func startBudget() throws {
        guard let store else { throw StorageError.cannotSave }
        defer { refresh() }
        try store.startBudget()
    }

    // MARK: Importing

    func chooseBankFile() {
        guard !isAsking, editor.leave() else { return }
        let panel = NSOpenPanel()
        panel.message = importMessage
        panel.prompt = "Continue"
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else { return notice = StorageError.cannotReadFile.message }
        openBankFile(data, named: url.lastPathComponent)
    }

    func openBankFile(_ data: Data, named name: String) {
        do {
            var current: RecordID<Account>?
            if case .account(let id) = screen { current = id }
            importForm = ImportForm(try BankFile(data), named: name, for: current, in: ledger, at: .now)
        } catch { notice = error.message }
    }

    func saveImport() {
        guard let form = importForm, let new = form.plan, !new.isEmpty else { return }
        let key = form.ids.key
        do { try save { try $0.add(new, key: key) } } catch {
            importForm?.problem = RegisterEditor.message(error)
            return
        }
        importForm = nil
        editor.canUndo(LedgerStep(name: "Import") { try $0.undo(new) } redo: { try $0.add(new, key: key) })
        go(to: .account(new.account))
        // A search could hide them.
        search = ""
        show(Arrival(added: new.addedIDs, settled: new.changedIDs, isWaiting: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }

    /// Gives payees imported earlier the names a new import would.
    func cleanUpPayees() {
        guard !isAsking, editor.leave() else { return }
        let cleanup = PayeeCleanup(ledger), count = cleanup.count
        guard count > 0 else { return notice = "There are no imported payees to clean up." }
        do { try save { try $0.apply(cleanup) } } catch { return notice = RegisterEditor.message(error) }
        editor.canUndo(LedgerStep(name: "Clean Up Payees") { try $0.undo(cleanup) } redo: { try $0.apply(cleanup) })
        notice = count == 1 ? "1 payee was cleaned up." : "\(count) payees were cleaned up."
    }

    /// Once the import window has closed, the new rows slide in. They stay marked for a moment, then fade to normal.
    private func show(_ new: Arrival) {
        arriving?.cancel()
        arrival = new
        arriving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.5)) { self?.arrival?.isWaiting = false }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.8)) { self?.arrival = nil }
        }
    }

    private func endArrival() {
        arriving?.cancel()
        arrival = nil
    }

    // MARK: Recovery code

    private func showCodeIfNeeded() {
        if let store, !store.hasRecoveryCode, !isCodePutOff, !isAsking, notice == nil { recoveryCode = RecoveryCode() }
    }

    func newRecoveryCode() {
        if store != nil, !isAsking, editor.leave() { recoveryCode = RecoveryCode() }
    }

    func keepRecoveryCode() {
        guard let code = recoveryCode, let store else { return }
        recoveryCode = nil
        do {
            if try !store.use(code) { notice = "The code opens your ledger, but some earlier backups couldn't be updated. They still open on this Mac." }
        } catch {
            isCodePutOff = true
            notice = "The new code couldn't be saved, so it won't work." + (store.hasRecoveryCode ? " Your old one still does." : "")
        }
        refresh()
    }

    func putOffRecoveryCode() {
        isCodePutOff = true
        recoveryCode = nil
    }

    private func unlock(_ typed: String) {
        attempt {
            guard let code = RecoveryCode(typed: typed) else { throw StorageError.wrongRecoveryCode }
            try LedgerStore.unlock(folder: folder, code: code, keeper: keeper)
            do {
                store = try LedgerStore(folder: folder, appID: appID, keeper: keeper)
                openingProblem = nil
            } catch {
                // The key works now, but the ledger itself may be damaged or missing.
                openingProblem = error as? StorageError ?? .cannotOpen
            }
        }
    }

    // MARK: Backup and export

    /// What happens to the data that is there now, which differs when it can't be opened.
    var restoreWarning: String {
        if store != nil { return "This replaces what's here now. The current data is backed up first." }
        return openingProblem == .needsRecoveryCode
            ? "This starts again from the copy you chose, with a new recovery code. The locked ledger and its backups are kept, but they aren't in the list of backups."
            : "This starts again from the copy you chose. The damaged file is kept, but it isn't in the list of backups."
    }

    func restore(_ source: LedgerStore.Source) {
        let success = if store != nil { "Restored. The data from before is in the list of backups." }
            else if openingProblem == .needsRecoveryCode { "Recovered. The locked ledger and its backups were kept, but they aren't in the list of backups." }
            else { "Recovered. The damaged file was kept, but it isn't in the list of backups." }
        attempt(success) {
            if let store {
                switch source {
                case .backup(let backup): try store.restore(backup)
                case .export(let file, let passphrase): try store.restore(export: file, passphrase: passphrase)
                }
            } else {
                store = try LedgerStore.recover(from: source, folder: folder, appID: appID, keeper: keeper)
                openingProblem = nil
            }
            forgetSteps()
        }
    }

    /// Replaces everything with what an empty ledger is first filled with.
    func startOver() {
        guard let store, let first else { return }
        attempt("Replaced. The data from before is in the list of backups.") {
            try store.startOver(with: first())
            forgetSteps()
        }
    }

    /// The undo steps belong to the old data. A change that fails keeps them.
    private func forgetSteps() {
        editor.reset()
        categoryEditor.reset()
        budgetEditor.reset()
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
        panel.nameFieldStringValue = EncryptedExport.fileName(ledger: ledgerName)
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
        case .unlock: unlock(typed)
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

    /// Builds again only what the change affects.
    private func refresh() {
        loadBackups()
        hasRecoveryCode = store?.hasRecoveryCode ?? false
        // Added to any other message, never in place of it.
        if let problem = store?.backupProblem { notice = [notice, problem.message].compactMap { $0 }.joined(separator: "\n\n") }
        guard let new = store?.ledger, new != ledger else { return }
        let old = ledger
        ledger = new
        if new.accounts != old.accounts || new.transactions != old.transactions || new.bankRows != old.bankRows {
            groups = AccountGroup.all(in: new)
            netWorth = groups.map(\.total).total()
            reviewCount = new.toReview.count
            matches = MatchChoice.all(in: new, dates: dates)
        }
        // A restore can bring back a ledger without the account on screen.
        if case .account(let id) = screen, new.accounts[id] == nil { screen = .allTransactions } else { loadRegister() }
        categoryEditor.refresh()
        if screen == .budget { budgetEditor.refresh() }
        if screen == .charts { chartViewer.refresh() }
    }

    /// Only the Saves tab and the recovery screen list them.
    private func loadBackups() {
        guard screen == .settings(.saves) || openingProblem != nil else { return }
        backups = LedgerStore.backups(in: folder)
            .map { BackupRow(backup: $0, madeAt: $0.madeAt, dates: dates, uses24Hours: uses24Hours) }
            .sorted { ($0.madeAt ?? .distantPast) > ($1.madeAt ?? .distantPast) }
    }

    // MARK: Register

    /// The account on screen, or nil when every account is.
    var account: AccountGroup.Row? {
        guard case .account(let id) = screen else { return nil }
        return groups.lazy.flatMap(\.rows).first { $0.id == id }
    }

    private func list(_ part: ChartPart) {
        go(to: .allTransactions)
        guard screen == .allTransactions else { return }
        chartPart = part
        loadRegister()
    }

    /// Back to every transaction.
    func showEverything() {
        guard chartPart != nil else { return }
        chartPart = nil
        loadRegister()
    }

    /// The row being edited stays, whatever it holds.
    private func keepOnly(_ part: ChartPart) {
        let wanted = ledger.charted(part.scope, in: part.categories, during: part.months)
        register.removeAll { !wanted.contains($0.id.transaction) && editor.target != .row($0.id) }
    }

    private func loadRegister() {
        switch screen {
        case .allTransactions:
            register = ledger.register()
            if let chartPart { keepOnly(chartPart) }
            editor.account = nil
        case .account(let id):
            register = ledger.register(for: id)
            editor.account = id
        case .budget, .charts, .settings:
            register = []
        }
        filterRows()
    }

    /// Waits for a short pause in typing. Clearing the search shows everything at once.
    private func searchChanged() {
        searching?.cancel()
        if search.isEmpty { return filterRows() }
        searching = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { self?.filterRows() }
        }
    }

    private func filterRows() {
        searching?.cancel()
        if search.isEmpty {
            rows = register
            return
        }
        let ready = prepared ?? RegisterSearch(register, dates: dates)
        prepared = ready
        var open: RegisterRow.ID?
        if case .row(let id) = editor.target { open = id }
        rows = ready.rows(matching: search, keeping: open)
    }
}

extension StorageError: DetailFreeError {}
