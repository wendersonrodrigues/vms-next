import Foundation

/// Dá a cada quadro da gravação a duração certa, um GOP (de um quadro-chave ao seguinte) por vez.
///
/// O fps do cabeçalho não é confiável: a câmera às vezes marca 15 num trecho gravado a 8 (no começo do arquivo
/// e em trechos do meio), e o vídeo corria e se separava do som. O áudio G.711 é um relógio exato
/// (8000 bytes = 1 s), então a duração de cada GOP é o áudio que veio dentro dele, dividida igualmente pelos quadros.
/// Sem áudio, vale o fps do cabeçalho, corrigido pela hora dos quadros-chave quando os dois discordam.
///
/// Os eventos saem na mesma ordem em que chegaram (áudio e vídeo intercalados), só atrasados até o próximo quadro-chave.
final class GOPTimer {
    enum Event {
        case video(XMMediaParser.Frame, duration: TimeInterval)
        case audio(Data, AudioCodec)
    }

    private enum Pending {
        case video(XMMediaParser.Frame)
        case audio(Data, AudioCodec)
    }

    private var pending: [Pending] = []
    private var frames = 0
    private var audioBytes = 0
    private var keyTime: Date?
    /// Duração por quadro do último GOP, para o fim do arquivo sem áudio.
    private(set) var lastDuration: TimeInterval?

    func frame(_ frame: XMMediaParser.Frame, headerFps: Int) -> [Event] {
        var out: [Event] = []
        if frame.isKeyframe {
            if frames > 0 { out = flush(nextKeyTime: frame.timestamp, headerFps: headerFps) }
            // O áudio de antes do quadro-chave pertence ao GOP anterior.
            audioBytes = 0
            keyTime = frame.timestamp
        }
        pending.append(.video(frame))
        frames += 1
        return out
    }

    func audio(_ data: Data, codec: AudioCodec) {
        pending.append(.audio(data, codec))
        audioBytes += data.count
    }

    /// Fim do arquivo: solta o último GOP.
    func finish(headerFps: Int) -> [Event] {
        flush(nextKeyTime: nil, headerFps: headerFps)
    }

    private func flush(nextKeyTime: Date?, headerFps: Int) -> [Event] {
        let duration = frames > 0 ? frameDuration(nextKeyTime: nextKeyTime, headerFps: headerFps) : 0
        if frames > 0 { lastDuration = duration }
        let out: [Event] = pending.map {
            switch $0 {
            case .video(let frame): return .video(frame, duration: duration)
            case .audio(let data, let codec): return .audio(data, codec)
            }
        }
        pending.removeAll()
        frames = 0
        return out
    }

    private func frameDuration(nextKeyTime: Date?, headerFps: Int) -> TimeInterval {
        let count = Double(frames)
        var span: TimeInterval
        if audioBytes > 0 {
            // Sem teto: com a câmera falhando vem um quadro só para vários segundos de som, e cortá-lo separava os dois.
            return max(Double(audioBytes) / 8000 / count, 1.0 / 60)
        } else if nextKeyTime == nil, let lastDuration {
            span = lastDuration * count
        } else {
            span = count / Double(max(headerFps, 1))
            // A hora do quadro-chave tem resolução de 1 s: só corrige quando a diferença passa disso.
            if let next = nextKeyTime, let key = keyTime {
                let seconds = next.timeIntervalSince(key)
                if seconds > 0, abs(seconds - span) > 1.5 { span = seconds }
            }
        }
        return min(max(span / count, 1.0 / 60), 1)
    }
}
