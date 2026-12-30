import AppKit
import SwiftUI
import Testing
@testable import VMSNext

@MainActor
struct PageFormTests {
    private final class Measured { var row: CGFloat = 0 }

    private func row(in window: CGFloat) -> CGFloat {
        let measured = Measured()
        let form = Form {
            Section("Título") {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in measured.row = width }
                }
                .frame(height: 5)
            }
        }
        let host = NSHostingView(rootView: form.pageForm().frame(width: window, height: 300))
        let holder = NSWindow(contentRect: NSRect(x: 0, y: 0, width: window, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        holder.isReleasedWhenClosed = false
        holder.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        return measured.row
    }

    /// As telas de Configurações acompanham a janela; o formulário do sistema parava nos 724 pt.
    @Test func rowFollowsWindow() {
        guard #available(macOS 15, *) else { return }
        for window: CGFloat in [514, 900, SettingsLayout.content] {
            #expect(row(in: window) == window - CompactLayout.formMargins)
        }
        #expect(row(in: 2000) == SettingsLayout.content - CompactLayout.formMargins)
    }

    /// O traço da rolagem é fino e fica no meio do espaço da barra.
    @Test func thinScrollBar() {
        #expect(ThinScroller.bar(in: NSRect(x: 2, y: 10, width: 14, height: 80), vertical: true) == NSRect(x: 6, y: 10, width: 6, height: 80))
        #expect(ThinScroller.bar(in: NSRect(x: 10, y: 2, width: 80, height: 14), vertical: false) == NSRect(x: 10, y: 6, width: 80, height: 6))
    }
}
