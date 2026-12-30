import SwiftUI
import Testing
@testable import VMSNext

/// Relógio de mentira: as ações só rodam quando o teste adianta o tempo.
@MainActor
private final class FakeClock {
    private var now = 0.0
    private var next = 0
    private var pending: [Int: (at: Double, action: () -> Void)] = [:]

    var schedule: DrawerState.Schedule {
        { delay, action in
            self.next += 1
            let id = self.next
            self.pending[id] = (self.now + delay, action)
            return { self.pending[id] = nil }
        }
    }

    func advance(_ seconds: Double) {
        let end = now + seconds
        while let first = pending.filter({ $0.value.at <= end + 1e-9 }).min(by: { $0.value.at < $1.value.at }) {
            pending[first.key] = nil
            now = first.value.at
            first.value.action()
        }
        now = end
    }
}

@MainActor @Suite struct TemplateDrawerTests {
    private let clock = FakeClock()

    private func drawer() -> DrawerState { DrawerState(schedule: clock.schedule) }

    @Test func opensAfterDelay() {
        let drawer = drawer()
        drawer.hover(true)
        clock.advance(0.11)
        #expect(!drawer.open)
        clock.advance(0.01)
        #expect(drawer.open)
    }

    @Test func quickPassDoesNotOpen() {
        let drawer = drawer()
        drawer.hover(true)
        clock.advance(0.05)
        drawer.hover(false)
        clock.advance(1)
        #expect(!drawer.open)
    }

    @Test func staysOpenCrossingButtons() {
        let drawer = drawer()
        drawer.hover(true)
        clock.advance(0.12)
        drawer.hover(false)
        clock.advance(0.3)
        drawer.hover(true)
        clock.advance(1)
        #expect(drawer.open)
        drawer.hover(false)
        clock.advance(0.34)
        #expect(drawer.open)
        clock.advance(0.01)
        #expect(!drawer.open)
    }

    @Test func closesAfterChoice() {
        let drawer = drawer()
        drawer.hover(true)
        clock.advance(0.12)
        drawer.chosen()
        // Mexer dentro do grupo não adia o fechamento.
        drawer.hover(true)
        clock.advance(0.24)
        #expect(drawer.open)
        clock.advance(0.01)
        #expect(!drawer.open)
        // Só reabre depois de sair e entrar de novo.
        drawer.hover(true)
        clock.advance(1)
        #expect(!drawer.open)
        drawer.hover(false)
        drawer.hover(true)
        clock.advance(0.12)
        #expect(drawer.open)
    }

    @Test func focusOpensAtOnce() {
        let drawer = drawer()
        drawer.focus(true)
        #expect(drawer.open)
        // Com o foco do teclado dentro, sair com o mouse não fecha.
        drawer.hover(true)
        drawer.hover(false)
        clock.advance(1)
        #expect(drawer.open)
        drawer.focus(false)
        #expect(!drawer.open)
        // Escolher pelo teclado fecha mesmo com o foco.
        drawer.focus(true)
        drawer.chosen()
        clock.advance(0.25)
        #expect(!drawer.open)
    }

    @Test func dismissAndRevealAtOnce() {
        let drawer = drawer()
        drawer.reveal()
        #expect(drawer.open)
        drawer.dismiss()
        #expect(!drawer.open)
        drawer.hover(true)
        clock.advance(0.12)
        drawer.dismiss()
        clock.advance(1)
        #expect(!drawer.open)
    }

    @Test func chosenStaysInPlaceWhileOpen() {
        let drawer = drawer()
        let all = ["auto", "a", "b"]
        func items(_ selected: String) -> [String] {
            DrawerState.items(all: all, pinned: drawer.pin(selected), selected: selected, open: drawer.open)
        }
        #expect(items("a") == ["a"])
        drawer.reveal()
        #expect(items("a") == ["auto", "b", DrawerState.plusID, "a"])
        // Escolher outro não troca a ordem com o grupo aberto.
        #expect(items("b") == ["auto", "b", DrawerState.plusID, "a"])
        drawer.dismiss()
        #expect(items("b") == ["b"])
    }

    @Test func pagesWaitForDrawerToClose() {
        let fit = MosaicFit(drawer: drawer())
        fit.measure(width: 1200, templates: 9, pages: 1, order: false)
        fit.drawer.reveal()
        fit.measure(templates: 10, pages: 3, order: true)
        #expect(!fit.hasPages && !fit.hasOrder)
        fit.drawer.dismiss()
        #expect(fit.hasPages && fit.hasOrder)
    }

    /// Largura reservada: abrir não muda o tamanho do item da barra, então os vizinhos não andam.
    @Test func reservedWidthDoesNotChange() {
        let drawer = drawer()
        let view = TemplateDrawer(drawer: drawer, selection: .constant(ViewTemplate.autoID), custom: [], onEdit: {})
        func width() -> CGFloat { NSHostingView(rootView: view).fittingSize.width }
        let closed = width()
        drawer.reveal()
        #expect(width() == closed)
        // A reserva é a do grupo aberto de verdade, sem sobra nem corte.
        let free = NSHostingView(rootView: view.group.fixedSize()).fittingSize.width
        #expect(closed == free)
    }

    @Test func narrowWithShorterRotation() {
        // Com o rodízio só no ícone, sobra lugar para os botões numa janela 70 pt menor.
        #expect(!MosaicRules.isNarrow(width: 616, templates: 8, pages: 1))
        #expect(MosaicRules.isNarrow(width: 615, templates: 8, pages: 1))
    }
}
