import AppKit
import SwiftUI

enum RegisterColumn: String, CaseIterable {
    case date, account, payee, category, memo, outflow, inflow, signed, balance

    var title: String { self == .signed ? "Amount" : rawValue.capitalized }

    var isMoney: Bool {
        switch self {
        case .outflow, .inflow, .signed, .balance: true
        case .date, .account, .payee, .category, .memo: false
        }
    }

    /// Narrow enough to be useful, but dates and amounts stay readable.
    var minimum: CGFloat {
        switch self {
        case .date: 92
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

/// Shares the width out. Dates and money get what they need, and the words share the rest.
/// Dragging an edge moves width between columns, so they always fill the window exactly.
struct RegisterColumnWidths: Equatable {
    static let gap: CGFloat = 12
    static let margin: CGFloat = 16

    let columns: [RegisterColumn]
    private let normal: [RegisterColumn: CGFloat]
    private let widths: [RegisterColumn: CGFloat]

    /// Zero for a column this register doesn't show.
    subscript(column: RegisterColumn) -> CGFloat { widths[column] ?? 0 }

    init(width: CGFloat, showsAccount: Bool, columns style: AmountColumns, changes: ColumnChanges = .init()) {
        // An account's own register shows its balance instead of its name.
        let columns: [RegisterColumn] = [.date] + (showsAccount ? [.account] : []) + [.payee, .category, .memo]
            + (style == .signed ? [.signed] : [.outflow, .inflow]) + (showsAccount ? [] : [.balance])
        var normal: [RegisterColumn: CGFloat] = [.date: 92, .outflow: 118, .inflow: 118, .signed: 118, .balance: 126].filter { columns.contains($0.key) }
        let shares: [RegisterColumn: CGFloat] = [.account: 0.9, .payee: 1.1, .category: 1.2, .memo: 0.7].filter { columns.contains($0.key) }
        let rest = max(240, width - normal.values.reduce(0, +) - Self.gap * CGFloat(columns.count - 1) - Self.margin * 2)
        let total = shares.values.reduce(0, +)
        for (column, share) in shares { normal[column] = rest * share / total }

        let moved = changes[columns]
        var widths = normal
        for column in columns { widths[column] = max(column.minimum, (normal[column] ?? 0) + (moved[column] ?? 0)) }
        // A smaller window, or the minimums, can leave the columns too wide together. The roomiest give way first.
        var spare = normal.values.reduce(0, +) - widths.values.reduce(0, +)
        if spare > 0 { widths[.payee, default: 0] += spare }
        for column in columns.sorted(by: { widths[$0, default: 0] - $0.minimum > widths[$1, default: 0] - $1.minimum }) where spare < 0 {
            let given = min(-spare, max(0, widths[column, default: 0] - column.minimum))
            widths[column, default: 0] -= given
            spare += given
        }
        self.columns = columns
        self.normal = normal
        self.widths = widths
    }

    /// The changes after dragging a column's right edge. Widening takes from the columns after it, nearest first.
    func dragging(_ column: RegisterColumn, by distance: CGFloat) -> [RegisterColumn: CGFloat] {
        guard let index = columns.firstIndex(of: column), index + 1 < columns.count else { return changes(from: widths) }
        var new = widths
        if distance < 0 {
            let moved = min(-distance, max(0, self[column] - column.minimum))
            new[column, default: 0] -= moved
            new[columns[index + 1], default: 0] += moved
        } else {
            var wanted = distance
            for next in columns[(index + 1)...] {
                let taken = min(wanted, max(0, self[next] - next.minimum))
                new[next, default: 0] -= taken
                new[column, default: 0] += taken
                wanted -= taken
            }
        }
        return changes(from: new)
    }

    /// The changes after putting one column back to its normal width.
    func resetting(_ column: RegisterColumn) -> [RegisterColumn: CGFloat] {
        dragging(column, by: (normal[column] ?? 0) - self[column])
    }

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
