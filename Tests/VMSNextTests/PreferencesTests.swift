import AppKit
import Testing
@testable import VMSNext

@MainActor
@Suite struct PreferencesTests {
    private let all = PreferencesSection.allCases

    @Test func sevenSectionsInOrder() {
        #expect(all == [.appearance, .files, .recording, .opening, .snapshot, .alerts, .background])
        #expect(all.map(\.title) == ["Aparência", "Arquivos", "Gravação no Mac", "Ao abrir o app",
                                     "Captura automática", "Alertas", "Segundo plano"].map {
            String(localized: String.LocalizationValue($0))
        })
    }

    @Test func titlesAndSymbolsDoNotRepeat() {
        #expect(Set(all.map(\.title)).count == all.count)
        #expect(Set(all.map(\.symbol)).count == all.count)
        for section in all {
            #expect(NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil) != nil)
        }
    }

    @Test func sidebarNarrowsBelow760OfWindow() {
        #expect(PreferencesLayout.sidebar(windowWidth: 640) == 180)
        #expect(PreferencesLayout.sidebar(windowWidth: 759) == 180)
        #expect(PreferencesLayout.sidebar(windowWidth: 760) == 220)
        #expect(PreferencesLayout.sidebar(windowWidth: 1440) == 220)
    }
}
