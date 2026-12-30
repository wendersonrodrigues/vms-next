import SwiftUI

/// Voltar e avançar o dia, sem passar de hoje.
enum DayStep {
    static func shifted(_ day: Date, by days: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
        guard let next = calendar.date(byAdding: .day, value: days, to: day) else { return day }
        return min(next, now)
    }
}

/// O texto de data mais largo do ano: guarda o lugar do botão, para as setas não andarem com o dia.
@MainActor
enum DayWidth {
    private static var cache: [String: String] = [:]
    /// A letra do botão (`ControlMetrics.font`, sem negrito), para medir o que aparece na tela.
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: AppFont.size, weight: .regular)

    static func widest(_ format: DayFormat, year: Bool, of date: Date) -> String {
        let calendar = Calendar.current
        let key = "\(format.rawValue)-\(year)-\(calendar.component(.year, from: date))-\(Locale.current.identifier)"
        if let text = cache[key] { return text }
        var widest = format.text(date, year: year)
        var width: CGFloat = 0
        if let interval = calendar.dateInterval(of: .year, for: date) {
            var day = interval.start
            while day < interval.end {
                let text = format.text(day, year: year)
                let size = (text as NSString).size(withAttributes: [.font: font]).width
                if size > width { (widest, width) = (text, size) }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        cache[key] = widest
        return widest
    }
}

/// Calendário aberto: só o grupo da data observa, para abrir sem redesenhar a tela de Gravações inteira.
private final class CalendarPopover: ObservableObject {
    @Published var isOpen = false
}

/// ‹ data ›, na barra da janela.
struct DayGroup: View {
    let day: Date
    /// De quem são os dias marcados no calendário; sem câmera, o calendário do sistema.
    let camera: Camera?
    let format: DayFormat
    /// Sem o ano na área estreita.
    let year: Bool
    let isToday: Bool
    /// Na tela cheia o calendário fecha.
    let fullscreen: Bool
    let onShift: (Int) -> Void
    let onSelect: (Date) -> Void

    @StateObject private var calendar = CalendarPopover()

    /// Data e Hoje mais apagados que o vídeo e os Arquivos.
    static let quiet = Color.primary.opacity(0.72)

    var body: some View {
        ControlGroupBox(label: String(localized: "Dia"), spacing: 0) {
            arrow("chevron.left", String(localized: "Dia anterior")) { onShift(-1) }
            calendarButton
            arrow("chevron.right", String(localized: "Próximo dia")) { onShift(1) }
                .disabled(isToday)
        }
        .onChange(of: fullscreen) { if fullscreen { calendar.isOpen = false } }
    }

    private func arrow(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 12) }
            .buttonStyle(SegmentStyle(padding: Space.s))
            .help(title)
            .accessibilityLabel(title)
    }

    private var calendarButton: some View {
        let fullDate = day.formatted(date: .complete, time: .omitted)
        return Button {
            calendar.isOpen = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "calendar")
                // O invisível segura a largura do maior texto do ano.
                ZStack {
                    dateText(DayWidth.widest(format, year: year, of: day))
                        .hidden()
                        .accessibilityHidden(true)
                    dateText(format.text(day, year: year))
                }
            }
        }
        .buttonStyle(SegmentStyle(selected: calendar.isOpen, idle: Self.quiet, padding: Space.s))
        .help(fullDate + "\n" + String(localized: "Escolher o dia no calendário"))
        .accessibilityLabel("Escolher o dia no calendário")
        .accessibilityValue(fullDate)
        .popover(isPresented: $calendar.isOpen, arrowEdge: .bottom) {
            if let camera {
                RecordingCalendar(camera: camera, selected: day, onSelect: select)
                    .appControls()
            } else {
                DatePicker("Dia", selection: Binding(get: { day }, set: select), in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding(Space.m)
            }
        }
    }

    private func dateText(_ text: String) -> some View {
        Text(text).fontWeight(.regular).monospacedDigit()
    }

    private func select(_ date: Date) {
        onSelect(date)
        calendar.isOpen = false
    }
}

/// Botão do painel lateral: o ícone e quantos arquivos o dia tem, com lugar para três algarismos.
struct SidePanelLabel: View {
    let count: Int

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "sidebar.right")
            CountBadge(count: count, minDigits: 3)
        }
    }
}
