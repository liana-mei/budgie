import AppKit
import SwiftUI

/// The sidebar beside everything else, right up to the window's edges. The Mac's own version floats in a panel with a gap around it.
struct SidebarLayout<Side: View, Detail: View>: View {
    @Environment(\.theme) private var theme
    @AppStorage("sidebarWidth") private var savedWidth = 280.0
    @AppStorage("showsSidebar") private var isShown = true
    /// Where a drag began, because the edge moves along with the pointer.
    @GestureState private var start: Double?
    @ViewBuilder let side: Side
    @ViewBuilder let detail: Detail

    /// At the standard text size. Narrower would cut balances short, and wider would squeeze the register.
    static func width(_ wanted: Double) -> Double { wanted.isFinite ? min(max(wanted, 250), 400) : 280 }

    var body: some View {
        HStack(spacing: 0) {
            if isShown {
                side.frame(width: theme.scaled(Self.width(savedWidth)))
                Rectangle().fill(theme.line).frame(width: 1).ignoresSafeArea()
                    .overlay { edge }
                    .zIndex(1)
            }
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(isShown ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.left") { isShown.toggle() }
            }
        }
        // Each side's color runs up behind the buttons.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background { ClearTitleBar() }
        .containerBackground(theme.page, for: .window)
    }

    private var edge: some View {
        Rectangle().fill(theme.clear)
            .frame(width: 9)
            .contentShape(.rect)
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($start) { _, start, _ in if start == nil { start = Self.width(savedWidth) } }
                .onChanged { drag in
                    savedWidth = Self.width((start ?? Self.width(savedWidth)) + drag.translation.width / theme.scale)
                })
            .accessibilityElement()
            .accessibilityLabel("Sidebar width")
            .accessibilityValue("\(Int(Self.width(savedWidth)))")
            .accessibilityAdjustableAction { savedWidth = Self.width(Self.width(savedWidth) + ($0 == .increment ? 20 : -20)) }
    }
}

/// Takes away the Mac's own color behind the window's buttons, so what is under it shows.
private struct ClearTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ finder: Finder, context: Context) { finder.clear() }

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            clear()
        }

        func clear() {
            window?.styleMask.insert(.fullSizeContentView)
            window?.titlebarAppearsTransparent = true
            window?.titlebarSeparatorStyle = .none
        }
    }
}
