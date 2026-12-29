import Foundation
import Testing
@testable import VMSNext

@Suite struct DayFormatTests {
    private let portuguese = Locale(identifier: "pt_BR")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private var date: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12))! }

    private func text(_ format: DayFormat, year: Bool = true, locale: Locale? = nil) -> String {
        format.text(date, year: year, locale: locale ?? portuguese, calendar: calendar)
    }

    @Test func shortHasNoFillerWords() {
        #expect(text(.short) == "29 dez. 2026")
        #expect(text(.short, year: false) == "29 dez.")
    }

    @Test func numericAndLong() {
        #expect(text(.numeric) == "29/12/2026")
        #expect(text(.numeric, year: false) == "29/12")
        #expect(text(.long) == "ter., 29 de dez. de 2026")
        #expect(text(.long, year: false) == "29 de dez.")
    }

    @Test func otherLanguagesKeepTheirOrder() {
        #expect(text(.short, locale: Locale(identifier: "en_US")) == "Dec 29, 2026")
    }
}
