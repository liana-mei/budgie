import Foundation

/// Which columns are hidden. One account's register and All Transactions each keep their own.
struct ColumnChoices: RawRepresentable, Equatable {
    static let settingName = "hiddenColumns"
    /// Source is extra, so it waits until you ask for it.
    private static let usual: Set<RegisterColumn> = [.source]

    private var hidden: [String: [String]] = [:]

    init() {}

    init?(rawValue: String) {
        guard let hidden = try? JSONDecoder().decode([String: [String]].self, from: Data(rawValue.utf8)) else { return nil }
        self.hidden = hidden
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(hidden)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// The columns that can be hidden. The date and amounts always stay.
    static func choices(showsAccount: Bool) -> [RegisterColumn] {
        (showsAccount ? [.account] : []) + [.payee, .category, .memo] + (showsAccount ? [] : [.balance]) + [.source]
    }

    subscript(showsAccount showsAccount: Bool) -> Set<RegisterColumn> {
        get {
            guard let names = hidden[Self.key(showsAccount)] else { return Self.usual }
            return Set(names.compactMap(RegisterColumn.init)).intersection(Self.choices(showsAccount: showsAccount))
        }
        set { hidden[Self.key(showsAccount)] = newValue.map(\.rawValue).sorted() }
    }

    private static func key(_ showsAccount: Bool) -> String { showsAccount ? "all" : "account" }
}
