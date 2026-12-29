import Foundation
import Testing
@testable import VMSNext

@Suite struct ScreenHistoryTests {
    private let now = Date(timeIntervalSince1970: 1_736_928_000)
    private let camera = UUID()

    private func place(_ mode: ViewMode, _ selection: SidebarItem? = .all) -> ScreenHistory.Place {
        .init(mode: mode, selection: selection)
    }

    @Test func goesBackAndForward() {
        var history = ScreenHistory(place(.home))
        history.visit(place(.live), now: now)
        history.visit(place(.events), now: now + 5)
        #expect(history.goBack() == place(.live))
        #expect(history.goBack() == place(.home))
        #expect(history.goBack() == nil)
        #expect(history.goForward() == place(.live))
        // Um caminho novo esquece o que estava à frente.
        history.visit(place(.recordings), now: now + 10)
        #expect(history.goForward() == nil)
        #expect(history.goBack() == place(.live))
    }

    /// Câmera e tela trocadas por um clique só: um passo. E o que o app muda por causa da volta não conta.
    @Test func oneClickIsOneStep() {
        var history = ScreenHistory(place(.live))
        history.visit(place(.live, .camera(camera)), now: now)
        history.visit(place(.settings, .camera(camera)), now: now + 0.02)
        #expect(history.back == [place(.live)])
        let back = history.goBack()!
        history.visit(back, now: now + 1)
        #expect(history.back.isEmpty)
        #expect(history.forward == [place(.settings, .camera(camera))])
    }

    @Test func rotationIsNotAStep() {
        var history = ScreenHistory(place(.live))
        history.visit(place(.live, .group("NVR")), quiet: true, now: now)
        #expect(history.back.isEmpty)
        #expect(history.current == place(.live, .group("NVR")))
    }

    /// Sem lista na tela, a câmera escolhida não faz diferença.
    @Test func selectionOnlyCountsWithTheList() {
        #expect(place(.home, .camera(camera)) == place(.home, .all))
        #expect(place(.live, .camera(camera)) != place(.live, .all))
    }
}
