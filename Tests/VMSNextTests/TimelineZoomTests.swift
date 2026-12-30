import Testing
@testable import VMSNext

@MainActor
@Suite struct TimelineZoomTests {
    /// Um zoom pronto centraliza no momento pedido.
    @Test func presetCentersOnTheMoment() {
        let zoom = TimelineZoom()
        zoom.show(span: 3600, around: 43_200)
        #expect(zoom.start == 41_400)
        #expect(zoom.end == 45_000)
    }

    /// Perto da meia-noite, a janela não passa das pontas do dia.
    @Test func presetStaysInsideTheDay() {
        let zoom = TimelineZoom()
        zoom.show(span: 3600, around: 0)
        #expect(zoom.start == 0)
        zoom.show(span: 3600, around: 86_399)
        #expect(zoom.end == 86_400)
    }

    /// 24 h é o dia inteiro, sem zoom; e não há janela menor que 10 minutos.
    @Test func wholeDayAndMinimum() {
        let zoom = TimelineZoom()
        zoom.show(span: 86_400, around: 43_200)
        #expect(!zoom.isZoomed)
        zoom.show(span: 60, around: 43_200)
        #expect(zoom.span == 600)
    }

    /// Janela de 1 h a partir das 11h30, com o vídeo anterior tocando às 9h (fora dela).
    private func zoomed() -> TimelineZoom {
        let zoom = TimelineZoom()
        zoom.reveal(32_400)
        zoom.show(span: 3600, around: 43_200)
        return zoom
    }

    /// 1º clique num trecho que começa antes da janela: o 2º clique no mesmo lugar tem de cair no mesmo horário.
    @Test func clickDoesNotMoveTheWindow() {
        let zoom = zoomed()
        zoom.reveal(43_200)
        zoom.expectClick(at: 36_000)
        zoom.reveal(36_004)
        zoom.reveal(36_005)
        #expect(zoom.start == 41_400)
    }

    /// Um tique do vídeo anterior ainda chega depois do clique: não move a janela nem gasta o aviso.
    @Test func previousVideoTickKeepsTheExpectedJump() {
        let zoom = zoomed()
        zoom.reveal(43_200)
        zoom.pan(by: 7200)
        zoom.expectClick(at: 36_000)
        zoom.reveal(43_201)
        #expect(zoom.start == 48_600)
        zoom.reveal(36_000)
        #expect(zoom.start == 48_600)
    }

    /// Horário digitado move a janela, e um salto de outro lugar não fica calado por um aviso velho.
    @Test func laterJumpStillMoves() {
        let zoom = zoomed()
        zoom.expectClick(at: 36_000)
        zoom.show(span: zoom.span, around: 7200)
        #expect(zoom.start == 5400)

        zoom.reveal(7200)
        zoom.expectClick(at: 36_000)
        // O clique não abriu; um alerta salta para outra hora.
        zoom.reveal(72_000)
        #expect(zoom.start == 71_100)
    }

    /// Depois do início do clique, com a agulha dentro da janela de novo, ela volta a ser seguida.
    @Test func followsAgainAfterTheClick() {
        let zoom = zoomed()
        zoom.expectClick(at: 41_390)
        zoom.reveal(41_390)
        #expect(zoom.start == 41_400)
        zoom.reveal(41_410)
        zoom.reveal(45_001)
        #expect(zoom.start == 44_101)
    }

    @Test func withoutZoomNothingChanges() {
        let zoom = TimelineZoom()
        zoom.expectClick(at: 36_000)
        zoom.reveal(36_000)
        #expect(zoom.start == 0)
        #expect(zoom.span == TimelineZoom.day)
    }
}
