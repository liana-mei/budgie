import BudgieCore
import SwiftUI

/// Your own colors to pick from instead of the standard ones. Kept in the app's own settings, not in the ledger.
struct CategoryPalette: RawRepresentable, Hashable {
    static let settingName = "categoryPalette"

    struct Problem: Error, Equatable {
        let message: String
    }

    /// Empty for the standard colors.
    let colors: [CategoryColor]

    var choices: [CategoryColor] { colors.isEmpty ? CategoryColor.standard : colors }
    var rawValue: String { colors.map(\.rawValue).joined(separator: ", ") }

    init() { colors = [] }

    init?(rawValue: String) {
        guard let palette = try? CategoryPalette(typed: rawValue) else { return nil }
        self = palette
    }

    /// Reads what someone typed in Settings, or says what to fix. Repeats are left out.
    init(typed text: String) throws(Problem) {
        var colors: [CategoryColor] = []
        for part in text.split(whereSeparator: { $0 == "," || $0.isNewline }) {
            let code = part.trimmingCharacters(in: .whitespaces)
            if code.isEmpty { continue }
            guard let color = CategoryColor(hex: code) else {
                throw Problem(message: "“\(code.prefix(20))” isn't a hex code. Use one like #2E86C9, with commas between them.")
            }
            if !colors.contains(color) { colors.append(color) }
        }
        self.colors = colors
    }
}

/// What is typed in the colors box. Nil when it isn't being edited.
@MainActor
final class CategoryPaletteTyping: ObservableObject {
    @Published var text: String?
    @Published private(set) var problem: String?

    func begin(_ palette: CategoryPalette) { (text, problem) = (palette.rawValue, nil) }
    func cancel() { (text, problem) = (nil, nil) }

    func type(_ new: String) { (text, problem) = (new, nil) }

    /// The palette to keep, or nil if something needs fixing first.
    func save() -> CategoryPalette? {
        do throws(CategoryPalette.Problem) {
            let palette = try CategoryPalette(typed: text ?? "")
            cancel()
            return palette
        } catch {
            problem = error.message
            return nil
        }
    }
}

struct CategoryPaletteRow: View {
    @Environment(\.theme) private var theme
    @ObservedObject var typing: CategoryPaletteTyping
    @Binding var palette: CategoryPalette

    private static let help = """
        Type hex codes with commas between them, such as #2E86C9, #B23A2E. They replace the standard colors.

        Categories keep the color they have until you change it.

        Leave it empty to go back to the standard colors.
        """

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent {
                if typing.text == nil {
                    HStack(spacing: 12) {
                        if palette.colors.isEmpty { Text("Standard").foregroundStyle(theme.quiet) }
                        TextButton("Edit") { typing.begin(palette) }.accessibilityLabel("Edit Category Colors")
                    }
                } else {
                    HStack {
                        TextButton("Cancel") { typing.cancel() }
                        TextButton("Save") { save() }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Category colors")
                    HoverNote(text: Self.help, isWarning: false)
                }
            }
            if let text = typing.text {
                TextField("Category colors", text: Binding { text } set: { typing.type($0) }, prompt: Text(verbatim: "#2E86C9, #B23A2E"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(1...8)
                    .onSubmit { save() }
                    .onExitCommand { typing.cancel() }
                if let problem = typing.problem { Text(problem).foregroundStyle(theme.moneyOut) }
            } else if !palette.colors.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(palette.colors, id: \.self) { color in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 3).fill(theme.category(color))
                                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(theme.line) }
                                .frame(width: 14, height: 14)
                            Text(color.rawValue).fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func save() {
        if let new = typing.save() { palette = new }
    }
}
