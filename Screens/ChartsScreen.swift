import BudgieCore
import Charts
import SwiftUI

/// What the mouse is over.
@MainActor
private final class ChartPointer: ObservableObject {
    struct Place: Equatable {
        let month: BudgetMonth
        /// Nil beside the bar, which only the Net chart notices.
        let block: ChartSheet.Block.ID?
        let spot: CGPoint
    }

    @Published var at: Place?
}

/// Spending, income and what was left, by month. Clicking a block lists its transactions.
struct ChartsScreen: View {
    @Environment(\.theme) private var theme
    @ObservedObject var viewer: ChartViewer
    @StateObject private var pointer = ChartPointer()

    private var sheet: ChartSheet { viewer.sheet }
    private var isNet: Bool { viewer.kind == .net }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                if sheet.series.isEmpty {
                    ContentUnavailableView(isNet ? "No Income or Spending" : "No \(viewer.kind.rawValue)", systemImage: "chart.bar")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    chart.padding()
                }
                Divider()
                legend.frame(width: theme.panelWidth)
            }
        }
        .background(theme.page)
        .navigationTitle("Charts")
        .toolbar(removing: .title)
        .onChange(of: viewer.kind) { pointer.at = nil }
        .onChange(of: viewer.opened) { pointer.at = nil }
        .onChange(of: viewer.span) { pointer.at = nil }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if viewer.opened != nil {
                    Button(action: viewer.goUp) {
                        Image(systemName: "chevron.left").font(theme.body).foregroundStyle(theme.accent).padding(4).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Back")
                    .accessibilityLabel("Back")
                }
                Text(viewer.path ?? viewer.kind.rawValue).font(theme.title).foregroundStyle(theme.text).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(isNet ? "Net" : "Total").font(theme.body).foregroundStyle(theme.quiet)
                    BalanceText(money: sheet.total, isTotal: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 24) {
                ForEach(ChartViewer.Kind.allCases) { kind in TabButton(kind.rawValue, isChosen: kind == viewer.kind) { viewer.kind = kind } }
                separator
                ForEach(ChartViewer.Span.allCases) { span in TabButton(span.rawValue, isChosen: span == viewer.span) { viewer.span = span } }
                if !isNet {
                    separator
                    TabButton("$", isChosen: !viewer.inPercent) { viewer.inPercent = false }.accessibilityLabel("Dollars")
                    TabButton("%", isChosen: viewer.inPercent) { viewer.inPercent = true }.accessibilityLabel("Percent")
                }
                if let leftOutNote { HoverNote(text: leftOutNote) }
                Spacer()
            }
        }
        .padding([.horizontal, .top])
    }

    private var separator: some View { Rectangle().fill(theme.line).frame(width: 1, height: theme.scaled(16)) }

    private var leftOutNote: String? {
        guard !sheet.leftOut.isEmpty else { return nil }
        let lines = sheet.leftOut.prefix(8).map { "\(sheet[$0.series]?.name ?? ""), \($0.month.title)" }
        let more = sheet.leftOut.count - lines.count
        return "Left out of the percentages, because the month's total was below zero:\n\n" + lines.joined(separator: "\n") + (more > 0 ? "\nand \(more) more" : "")
    }

    // MARK: Chart

    private var chart: some View {
        let series = Dictionary(uniqueKeysWithValues: sheet.series.map { ($0.id, $0) })
        let ticks = sheet.ticks
        return Chart {
            ForEach(sheet.blocks) { block in
                BarMark(x: .value("Month", block.id.month.text), yStart: .value("From", block.from), yEnd: .value("To", block.to), width: .ratio(0.7))
                    .foregroundStyle(theme.series(series[block.id.series]))
                    .opacity(isLit(block.id) ? 1 : 0.55)
                    .accessibilityLabel("\(sheet[block.id.series]?.name ?? ""), \(block.id.month.title)")
                    .accessibilityValue(block.amount.dollars)
                // A thin gap between blocks, so two alike colors still look apart.
                if block.from != 0 {
                    RectangleMark(x: .value("Month", block.id.month.text), y: .value("From", block.from), width: .ratio(0.7), height: .fixed(1))
                        .foregroundStyle(theme.page)
                        .accessibilityHidden(true)
                }
            }
            RuleMark(y: .value("Zero", 0)).foregroundStyle(theme.quiet).lineStyle(StrokeStyle(lineWidth: 1)).accessibilityHidden(true)
            if isNet { netLine }
        }
        .chartXScale(domain: sheet.months.map(\.text))
        .chartYScale(domain: (ticks.first ?? 0)...max(ticks.last ?? 0, (ticks.first ?? 0) + 1))
        .chartXAxis {
            AxisMarks(values: labelled.map(\.text)) { value in
                AxisValueLabel {
                    if let text = value.as(String.self), let month = BudgetMonth(text) {
                        Text(label(month)).font(theme.body).foregroundStyle(theme.quiet).multilineTextAlignment(.center).fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { value in
                AxisGridLine().foregroundStyle(theme.line)
                AxisValueLabel {
                    if let height = value.as(Double.self) { Text(label(height)).font(theme.ledger).foregroundStyle(theme.quiet) }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { space in
                let size = space.size
                let plot = proxy.plotFrame.map { space[$0] } ?? .zero
                Rectangle().fill(theme.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        if case .active(let spot) = phase, let month = month(at: spot, proxy, plot),
                           case let block = block(at: spot, in: month, proxy, plot), block != nil || isNet {
                            pointer.at = .init(month: month, block: block?.id, spot: spot)
                        } else {
                            pointer.at = nil
                        }
                    }
                    .onTapGesture { spot in
                        if let month = month(at: spot, proxy, plot), let id = block(at: spot, in: month, proxy, plot)?.id { viewer.list(id.series, in: id.month) }
                    }
                if let pointed = pointer.at {
                    note(pointed)
                        .fixedSize()
                        // Beside the pointer, on the side with more room.
                        .alignmentGuide(.leading) { pointed.spot.x > size.width / 2 ? $0.width + 12 : -12 }
                        .alignmentGuide(.top) { pointed.spot.y > size.height / 2 ? $0.height : 0 }
                        .frame(width: 0, height: 0, alignment: .topLeading)
                        .offset(x: pointed.spot.x, y: pointed.spot.y)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    /// What was left each month, with an edge in the page's color so it stands out from the bars.
    @ChartContentBuilder private var netLine: some ChartContent {
        let totals = sheet.totals
        ForEach(totals, id: \.month) { month, amount in
            LineMark(x: .value("Month", month.text), y: .value("Net", Double(amount.cents) / 100), series: .value("Line", "edge"))
                .foregroundStyle(theme.page)
                .lineStyle(StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
        }
        ForEach(totals, id: \.month) { month, amount in
            LineMark(x: .value("Month", month.text), y: .value("Net", Double(amount.cents) / 100), series: .value("Line", "net"))
                .foregroundStyle(theme.text)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
        }
        ForEach(totals, id: \.month) { month, amount in
            PointMark(x: .value("Month", month.text), y: .value("Net", Double(amount.cents) / 100))
                .foregroundStyle(theme.text)
                .symbolSize(totals.count > 36 ? 12 : 50)
                .accessibilityLabel("Net, \(month.title)")
                .accessibilityValue(amount.dollars)
        }
    }

    private func isLit(_ id: ChartSheet.Block.ID) -> Bool {
        guard let pointed = pointer.at else { return true }
        return isNet ? pointed.month == id.month : pointed.block == id
    }

    private func month(at spot: CGPoint, _ proxy: ChartProxy, _ plot: CGRect) -> BudgetMonth? {
        plot.contains(spot) ? proxy.value(atX: spot.x - plot.minX, as: String.self).flatMap(BudgetMonth.init) : nil
    }

    private func block(at spot: CGPoint, in month: BudgetMonth, _ proxy: ChartProxy, _ plot: CGRect) -> ChartSheet.Block? {
        proxy.value(atY: spot.y - plot.minY, as: Double.self).flatMap { sheet.block(in: month, at: $0) }
    }

    private func note(_ pointed: ChartPointer.Place) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if isNet {
                Text(pointed.month.title).font(theme.body).foregroundStyle(theme.quiet)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                    ForEach(sheet.series) { one in amount(one.name, one.amounts[sheet.months.firstIndex(of: pointed.month) ?? 0]) }
                    amount("Net", sheet.totals.first { $0.month == pointed.month }?.amount ?? .zero, isBold: true)
                }
            } else if let block = sheet.blocks.first(where: { $0.id == pointed.block }) {
                Text(sheet[block.id.series]?.name ?? "").font(theme.body).foregroundStyle(theme.text)
                Text(block.id.month.title).font(theme.body).foregroundStyle(theme.quiet)
                HStack(spacing: 10) {
                    Text(block.amount.dollars).foregroundStyle(theme.text)
                    if let percent = block.percent { Text(Self.percent(percent)).foregroundStyle(theme.quiet) }
                }
                .font(theme.ledger)
            }
        }
        .padding(10)
        .background { RoundedRectangle(cornerRadius: 6).fill(theme.page) }
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line) }
        .raised()
        .accessibilityHidden(true)
    }

    private func amount(_ name: String, _ money: Money, isBold: Bool = false) -> some View {
        GridRow {
            Text(name).font(isBold ? theme.bodyBold : theme.body)
            Text(money.dollars).font(isBold ? theme.ledgerBold : theme.ledger).gridColumnAlignment(.trailing)
        }
        .foregroundStyle(theme.text)
    }

    /// At most about a dozen, so they never run into each other.
    private var labelled: [BudgetMonth] {
        let step = [1, 3, 6, 12, 24, 60].first { sheet.months.count <= $0 * 12 } ?? 120
        // Counted from January, so a year's first month is always among them.
        return sheet.months.filter { ($0.firstDay.year * 12 + $0.firstDay.month - 1) % step == 0 }
    }

    private func label(_ month: BudgetMonth) -> String {
        let name = String(DateStyle.months[month.firstDay.month - 1].prefix(3))
        return month.firstDay.month == 1 || month == labelled.first ? "\(name)\n\(month.firstDay.year)" : name
    }

    private func label(_ height: Double) -> String {
        if viewer.inPercent { return "\(Int(height.rounded()))%" }
        let text = Money(cents: Int((height * 100).rounded())).dollars
        return text.hasSuffix(".00") ? String(text.dropLast(3)) : text
    }

    private static func percent(_ value: Double) -> String { value > 0 && value < 1 ? "<1%" : "\(Int(value.rounded()))%" }

    // MARK: Legend

    private var legend: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sheet.series) { one in
                        Button { one.canOpen ? viewer.open(one) : viewer.list(one.id) } label: {
                            line(one.name, one.total, canOpen: one.canOpen, isPointedAt: !isNet && pointer.at?.block?.series == one.id) {
                                Circle().foregroundStyle(theme.series(one)).frame(width: theme.scaled(10), height: theme.scaled(10))
                            }
                        }
                            .buttonStyle(.plain)
                            .help(one.canOpen ? "Show what's inside" : "Show transactions")
                            .contextMenu { Button("Show Transactions") { viewer.list(one.id) } }
                    }
                    if isNet, !sheet.series.isEmpty {
                        line("Net", sheet.total) { Capsule().fill(theme.text).frame(width: theme.scaled(10), height: 2) }
                    }
                }
                .padding(.vertical, 8)
            }
            if viewer.kind != .income {
                Divider()
                Toggle(isOn: $viewer.includesMoves) { Text("Include investing and loan payments").font(theme.body).foregroundStyle(theme.text) }
                    .toggleStyle(.checkbox)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }

    private func line(_ name: String, _ total: Money, canOpen: Bool = false, isPointedAt: Bool = false, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 8) {
            mark()
            Text(name).font(theme.body).foregroundStyle(theme.text).lineLimit(1)
            if canOpen { Image(systemName: "chevron.right").font(theme.body).foregroundStyle(theme.quiet) }
            Spacer()
            Text(total.dollars).font(theme.ledger).foregroundStyle(theme.text).lineLimit(1).layoutPriority(1)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(isPointedAt ? theme.selection : theme.clear)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
