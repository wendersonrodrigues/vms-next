import Foundation
import QuartzCore

/// Onde o vídeo está e quanto já chegou. Fica fora do `RecordingPlayer` porque a tela de Gravações inteira o observa:
/// com o relógio nele, cada quadro redesenhava tudo e o botão de pausa esperava na fila.
@MainActor
final class PlaybackProgress: ObservableObject {
    /// O mesmo relógio, avisado só quando muda o segundo: agulha, miniatura do dia e campo de horário.
    @MainActor
    final class Second: ObservableObject {
        @Published fileprivate(set) var clock: Date?
    }

    /// No máximo tantos avisos por segundo com o vídeo tocando.
    private static let interval: CFTimeInterval = 1.0 / 15

    @Published private(set) var clock: Date?
    @Published private(set) var bufferedStart: TimeInterval = 0
    @Published private(set) var bufferedEnd: TimeInterval = 0
    let second = Second()
    private var published: CFTimeInterval = 0

    /// `playing`: só o andar normal do vídeo é espaçado; pausa, salto e fim aparecem na hora.
    func update(clock new: Date?, bufferedStart start: TimeInterval, bufferedEnd end: TimeInterval, playing: Bool,
                now: CFTimeInterval = CACurrentMediaTime())
    {
        if bufferedStart != start { bufferedStart = start }
        if bufferedEnd != end { bufferedEnd = end }
        guard new != clock else { return }
        if playing, let new, let clock, (0 ... 2).contains(new.timeIntervalSince(clock)),
           now - published < Self.interval { return }
        published = now
        clock = new
        if Self.whole(new) != Self.whole(second.clock) { second.clock = new }
    }

    private static func whole(_ date: Date?) -> TimeInterval? { date?.timeIntervalSince1970.rounded(.down) }
}
