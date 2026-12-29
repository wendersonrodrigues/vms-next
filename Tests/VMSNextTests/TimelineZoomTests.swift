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
}
