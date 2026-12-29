import Foundation

/// Como o app escreve as datas (Preferências › Aparência): curta, só números ou por extenso.
enum DayFormat: String, CaseIterable, Identifiable {
    case short, numeric, long

    var id: String { rawValue }

    /// "29 dez. 2026", "29/12/2026" ou "ter., 29 de dez. de 2026". Sem o ano, nos lugares apertados.
    func text(_ date: Date, year: Bool = true, locale: Locale = .current, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        switch self {
        case .short:
            // Em português o sistema põe "de" entre as partes: aqui elas são só juntadas.
            if locale.language.languageCode == .portuguese {
                var parts = [date.formatted(style.day()), date.formatted(style.month(.abbreviated))]
                if year { parts.append(date.formatted(style.year())) }
                return parts.joined(separator: " ")
            }
            style = style.day().month(.abbreviated)
        case .numeric:
            style = style.day(.twoDigits).month(.twoDigits)
        case .long:
            style = style.day().month(.abbreviated)
            if year { style = style.weekday(.abbreviated) }
        }
        return date.formatted(year ? style.year() : style)
    }

    /// Com a hora e os segundos: "29 dez. 2026, 18:17:32".
    func timeText(_ date: Date) -> String {
        text(date) + ", " + date.formatted(date: .omitted, time: .standard)
    }
}
