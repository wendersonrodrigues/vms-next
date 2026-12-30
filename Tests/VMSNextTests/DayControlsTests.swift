import SwiftUI
import Testing
@testable import VMSNext

/// A barra do dia e do painel não podem mudar de largura: a ‹ sairia de baixo do mouse.
@MainActor @Suite struct DayControlsTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func width<V: View>(_ view: V) -> CGFloat { NSHostingView(rootView: view).fittingSize.width }

    private func group(_ day: Date, _ format: DayFormat, year: Bool) -> DayGroup {
        DayGroup(day: day, camera: nil, format: format, year: year, isToday: false, fullscreen: false,
                 onShift: { _ in }, onSelect: { _ in })
    }

    @Test func dayGroupKeepsWidth() async throws {
        let days = [date(2026, 12, 1), date(2026, 12, 27)] + (1 ... 12).map { date(2026, $0, 8) }
        for format in DayFormat.allCases {
            for year in [true, false] {
                var widths: Set<CGFloat> = []
                for day in days {
                    widths.insert(width(group(day, format, year: year)))
                    // Cede a linha principal: os testes que medem tempo rodam nela também.
                    try await Task.sleep(for: .milliseconds(1))
                }
                #expect(widths.count == 1, "\(format) ano \(year): \(widths)")
            }
        }
    }

    @Test func badgeKeepsWidth() {
        let widths = Set([0, 8, 48, 168].map { width(SidePanelLabel(count: $0)) })
        #expect(widths.count == 1, "\(widths)")
    }

    @Test func previousDayWorksRepeatedly() {
        let now = date(2027, 1, 1)
        var day = now
        for _ in 0 ..< 5 { day = DayStep.shifted(day, by: -1, now: now) }
        #expect(Calendar.current.isDate(day, inSameDayAs: date(2026, 12, 27)))
        // Para a frente, nunca passa de agora.
        #expect(DayStep.shifted(now, by: 1, now: now) == now)
    }
}
