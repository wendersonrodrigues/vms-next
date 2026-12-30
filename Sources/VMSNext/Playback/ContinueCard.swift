import SwiftUI

/// O que o aviso do fim do trecho oferece.
enum ContinueOffer: Equatable {
    case recording(Recording, gap: TimeInterval), nextDay(Date), endOfDay

    /// Depois de `.offer` ou `.none`. `day` antes de hoje oferece o dia seguinte. nil com `.play`.
    static func after(_ current: Recording, following: Following, day: Date, now: Date,
                      calendar: Calendar = .current) -> ContinueOffer? {
        switch following {
        case .play:
            return nil
        case let .offer(next):
            return .recording(next, gap: next.begin.timeIntervalSince(current.end))
        case .none:
            let shown = calendar.startOfDay(for: day)
            guard shown < calendar.startOfDay(for: now),
                  let next = calendar.date(byAdding: .day, value: 1, to: shown) else { return .endOfDay }
            return .nextDay(next)
        }
    }

    /// De onde o trecho oferecido começa: se ele cobre o fim do atual, segue dali.
    static func start(of next: Recording, after current: Recording) -> Date {
        current.end < next.end ? max(next.begin, current.end) : next.begin
    }

    /// Linha do intervalo; nil com menos de 1 min.
    static func gapText(_ gap: TimeInterval, onlyDownloaded: Bool) -> String? {
        guard gap >= 60 else { return nil }
        let hours = Int(gap) / 3600, minutes = Int(gap) % 3600 / 60
        let length = hours == 0 ? String(localized: "\(minutes) min")
            : minutes == 0 ? String(localized: "\(hours) h") : String(localized: "\(hours) h \(minutes) min")
        return onlyDownloaded ? String(localized: "Intervalo de \(length) sem vídeo baixado")
            : String(localized: "Intervalo de \(length) sem gravação")
    }

    /// nil = só o botão (depois de uma falha, o título é o erro).
    var title: String {
        switch self {
        case .recording: return String(localized: "Fim do trecho gravado")
        case .nextDay: return String(localized: "Fim das gravações do dia")
        case .endOfDay: return String(localized: "Não há mais trechos neste dia")
        }
    }

    /// Texto do botão; `start` é de onde o trecho oferecido começa. nil = não há o que continuar.
    func buttonText(start: Date?) -> String? {
        switch self {
        case let .recording(next, _):
            return String(localized: "Continuar às \(RecordingTimeline.clockText(start ?? next.begin))")
        case let .nextDay(day):
            return String(localized: "Continuar em \(day.formatted(.dateTime.day(.twoDigits).month(.twoDigits)))")
        case .endOfDay:
            return nil
        }
    }
}

/// Aviso no centro da imagem quando o trecho acaba (ou falha) e há, ou não, o que continuar.
struct ContinueCard: View {
    let offer: ContinueOffer
    /// De onde o trecho oferecido começa.
    let start: Date?
    /// Erro do vídeo, no lugar do título.
    let failure: String?
    let onlyDownloaded: Bool
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: Space.s) {
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            } else {
                Text(offer.title).font(AppFont.heading)
            }
            if let text = offer.buttonText(start: start) {
                Button(text, action: onContinue)
                    .buttonStyle(.appProminent)
                    // Enter só com o foco no botão: como atalho padrão, roubaria o do campo de horário.
                    .onKeyPress(.return) {
                        onContinue()
                        return .handled
                    }
            }
            if case let .recording(_, gap) = offer, let text = ContinueOffer.gapText(gap, onlyDownloaded: onlyDownloaded) {
                Text(text).font(.caption).foregroundStyle(.white.opacity(0.75))
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(Space.l)
        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: Radius.control))
        .padding(Space.m)
        .accessibilityElement(children: .contain)
    }
}
