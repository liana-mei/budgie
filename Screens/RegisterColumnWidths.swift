import AppKit
import BudgieCore
import SwiftUI

enum RegisterColumn: String, CaseIterable {
    case date, account, payee, category, memo, outflow, inflow, signed, balance, source

    var title: String { self == .signed ? "Amount" : rawValue.capitalized }

    var isMoney: Bool {
        switch self {
        case .outflow, .inflow, .signed, .balance: true
        case .date, .account, .payee, .category, .memo, .source: false
        }
    }

    /// Narrow enough to be useful, but dates and amounts stay readable.
    /// The date's depends on how dates are shown.
    fileprivate func minimum(dateWidth: CGFloat) -> CGFloat {
        switch self {
        case .date: dateWidth
        case .source: 80
        case .outflow, .inflow, .signed, .balance: 96
        case .account, .payee, .category, .memo: 60
        }
    }
}

/// How far each column has been dragged from its normal width. Each kind of register keeps its own,
/// because they don't show the same columns.
struct ColumnChanges: RawRepresentable, Equatable {
    static let settingName = "registerColumns"

    private var all: [String: [String: Double]] = [:]

    init() {}

    init?(rawValue: String) {
        guard let all = try? JSONDecoder().decode([String: [String: Double]].self, from: Data(rawValue.utf8)) else { return nil }
        // Dragging can't get near this. Anything larger is damage, and could stop the register from drawing.
        self.all = all.mapValues { $0.filter { abs($0.value) <= 10_000 } }
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(all)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    subscript(columns: [RegisterColumn]) -> [RegisterColumn: CGFloat] {
        get {
            let saved = all[Self.key(columns)] ?? [:]
            return Dictionary(uniqueKeysWithValues: columns.compactMap { column in saved[column.rawValue].map { (column, CGFloat($0)) } })
        }
        set {
            let new = newValue.filter { abs($0.value) >= 0.5 }
            all[Self.key(columns)] = new.isEmpty ? nil : Dictionary(uniqueKeysWithValues: new.map { ($0.key.rawValue, Double($0.value)) })
        }
    }

    private static func key(_ columns: [RegisterColumn]) -> String { columns.map(\.rawValue).joined(separator: "-") }
}

/// The most characters any amount takes in each money column, so the columns can fit them.
struct LongestAmounts: Equatable {
    /// Room for "$1,234.56", so a small first amount doesn't make a narrow column.
    private static let fewest = 9

    private var characters: [RegisterColumn: Int] = [:]

    init(_ rows: [RegisterRow] = []) {
        let amounts = rows.map(\.amount), balances = rows.compactMap(\.balance)
        // The largest and smallest are the longest, so only they are written out.
        let (most, least) = (amounts.max() ?? .zero, amounts.min() ?? .zero)
        characters[.inflow] = max(most, .zero).size.count
        characters[.outflow] = min(least, .zero).size.count
        characters[.signed] = max(most.dollars.count, least.dollars.count)
        characters[.balance] = max((balances.max() ?? .zero).dollars.count, (balances.min() ?? .zero).dollars.count)
    }

    func widths(_ theme: Theme) -> [RegisterColumn: CGFloat] { characters.mapValues { theme.amountWidth(max(Self.fewest, $0)) } }
}

/// Shares the width out. Dates and money get what they need, and the words share the rest.
/// Columns can be dragged wider than the window, and never leave a gap at its edge.
struct RegisterColumnWidths: Equatable {
    static let gap: CGFloat = 12
    static let margin: CGFloat = 16
    /// For the icon that says a row is pending or to review. It has no heading, and can't be hidden or resized.
    static let icon: CGFloat = 24
    /// Where the first heading starts.
    static let start = margin + icon

    let columns: [RegisterColumn]
    private let dateWidth: CGFloat
    private let normal: [RegisterColumn: CGFloat]
    private let widths: [RegisterColumn: CGFloat]

    /// Zero for a column this register doesn't show.
    subscript(column: RegisterColumn) -> CGFloat { widths[column] ?? 0 }

    func shows(_ column: RegisterColumn) -> Bool { columns.contains(column) }

    func minimum(_ column: RegisterColumn) -> CGFloat { column.minimum(dateWidth: dateWidth) }

    init(width: CGFloat, showsAccount: Bool, columns style: AmountColumns, hidden: Set<RegisterColumn> = [.source], dateWidth: CGFloat = 92,
         amountWidths: [RegisterColumn: CGFloat] = [:], changes: ColumnChanges = .init()) {
        // An account's own register shows its balance instead of its name.
        let all: [RegisterColumn] = [.date] + (showsAccount ? [.account] : []) + [.payee, .category, .memo]
            + (style == .signed ? [.signed] : [.outflow, .inflow]) + (showsAccount ? [] : [.balance]) + [.source]
        let columns = all.filter { !hidden.contains($0) }
        var normal: [RegisterColumn: CGFloat] = [.date: dateWidth, .source: 92, .outflow: 118, .inflow: 118, .signed: 118, .balance: 126]
            .merging(amountWidths) { max($0, $1) }.filter { columns.contains($0.key) }
        let shares: [RegisterColumn: CGFloat] = [.account: 0.9, .payee: 1.1, .category: 1.2, .memo: 0.7].filter { columns.contains($0.key) }
        // The words get narrow before the money is pushed past the window's edge.
        let least = shares.keys.map { $0.minimum(dateWidth: dateWidth) }.reduce(0, +)
        let rest = max(0, width - least - normal.values.reduce(0, +) - Self.gap * CGFloat(columns.count - 1) - Self.start - Self.margin)
        let total = shares.values.reduce(0, +)
        if shares.isEmpty { normal[.date, default: 0] += rest }
        for (column, share) in shares { normal[column] = column.minimum(dateWidth: dateWidth) + rest * share / total }

        let moved = changes[columns]
        var widths = normal
        for column in columns { widths[column] = max(column.minimum(dateWidth: dateWidth), (normal[column] ?? 0) + (moved[column] ?? 0)) }
        // Never leave a gap at the end. Too wide is fine, because the register scrolls.
        let spare = normal.values.reduce(0, +) - widths.values.reduce(0, +)
        if spare > 0 {
            let widest = columns.contains(.payee) ? .payee : columns.first { shares[$0] != nil } ?? .date
            widths[widest, default: 0] += spare
        }
        self.columns = columns
        self.dateWidth = dateWidth
        self.normal = normal
        self.widths = widths
    }

    /// Every column, with the gaps and margins. Wider than the window once columns have been widened.
    var total: CGFloat { sum(widths) + Self.gap * CGFloat(columns.count - 1) + Self.start + Self.margin }

    /// The changes after dragging a column's right edge. Only that column changes, unless the columns would
    /// no longer fill the window. Then the next one takes up the space.
    func dragging(_ column: RegisterColumn, by distance: CGFloat) -> [RegisterColumn: CGFloat] {
        var new = widths
        new[column] = min(max(self[column] + distance, minimum(column)), max(Self.widest, self[column]))
        let gap = sum(normal) - sum(new)
        if gap > 0, let index = columns.firstIndex(of: column) {
            // The last column has no next one, so it can't shrink past the window's edge.
            new[index + 1 < columns.count ? columns[index + 1] : column, default: 0] += gap
        }
        return changes(from: new)
    }

    /// The changes after putting one column back to its normal width.
    func resetting(_ column: RegisterColumn) -> [RegisterColumn: CGFloat] {
        let distance = (normal[column] ?? 0) - self[column]
        var new = changes(from: widths).merging(dragging(column, by: distance)) { $1 }
        // Takes back what the next column gained when this one was made narrower.
        if distance > 0, let index = columns.firstIndex(of: column), index + 1 < columns.count {
            new[columns[index + 1], default: 0] -= min(distance, max(0, new[columns[index + 1]] ?? 0))
        }
        return new
    }

    private static let widest: CGFloat = 2_000

    private func sum(_ widths: [RegisterColumn: CGFloat]) -> CGFloat { widths.values.reduce(0, +) }

    private func changes(from widths: [RegisterColumn: CGFloat]) -> [RegisterColumn: CGFloat] {
        widths.merging(normal) { $0 - $1 }
    }
}

/// The edge between two column headings. Drag it to resize, or double-click it for the normal width.
struct ColumnEdge: View {
    @Environment(\.theme) private var theme
    let column: RegisterColumn
    let widths: RegisterColumnWidths
    @Binding var changes: ColumnChanges

    var body: some View {
        Rectangle()
            .fill(theme.line)
            .frame(width: 1, height: 14)
            .frame(width: RegisterColumnWidths.gap, height: 24)
            .overlay {
                EdgeHandle(widths: widths) { start, distance in
                    changes[start.columns] = start.dragging(column, by: distance)
                } onReset: {
                    changes[widths.columns] = widths.resetting(column)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(column.title) column width")
            .accessibilityValue("\(Int(widths[column]))")
            .accessibilityAdjustableAction { direction in
                changes[widths.columns] = widths.dragging(column, by: direction == .increment ? 20 : -20)
            }
    }
}

/// Follows the mouse. A Mac view rather than a SwiftUI gesture, so the tests can drag it.
private struct EdgeHandle: NSViewRepresentable {
    let widths: RegisterColumnWidths
    let onDrag: (_ start: RegisterColumnWidths, _ distance: CGFloat) -> Void
    let onReset: () -> Void

    func makeNSView(context: Context) -> Handle { Handle(self) }
    func updateNSView(_ handle: Handle, context: Context) { handle.edge = self }

    final class Handle: NSView {
        var edge: EdgeHandle
        /// Where the drag began, and the widths then, because the edge itself moves along with the mouse.
        private var start: (x: CGFloat, widths: RegisterColumnWidths)?

        init(_ edge: EdgeHandle) {
            self.edge = edge
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .columnResize) }

        override func mouseDown(with event: NSEvent) {
            start = event.clickCount == 1 ? (event.locationInWindow.x, edge.widths) : nil
            if event.clickCount == 2 { edge.onReset() }
        }

        override func mouseDragged(with event: NSEvent) {
            if let start { edge.onDrag(start.widths, event.locationInWindow.x - start.x) }
        }

        override func mouseUp(with event: NSEvent) { start = nil }
    }
}
