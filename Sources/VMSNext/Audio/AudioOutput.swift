import AVFoundation
import Foundation

enum AudioCodec {
    /// G.711 lei A (PCMA), o mais comum nas câmeras Xiongmai.
    case alaw
    /// G.711 lei µ (PCMU).
    case ulaw
}

/// Decodificação G.711 (8 bits por amostra → PCM 16 bits).
enum G711 {
    static func decode(_ bytes: Data, codec: AudioCodec) -> [Int16] {
        bytes.map { codec == .alaw ? alaw($0) : ulaw($0) }
    }

    private static func alaw(_ value: UInt8) -> Int16 {
        let a = value ^ 0x55
        var t = Int16(a & 0x0F) << 4
        let segment = (a & 0x70) >> 4
        switch segment {
        case 0: t += 8
        case 1: t += 0x108
        default: t = (t + 0x108) << (segment - 1)
        }
        return a & 0x80 != 0 ? t : -t
    }

    private static func ulaw(_ value: UInt8) -> Int16 {
        let u = ~value
        var t = (Int16(u & 0x0F) << 3) + 0x84
        t <<= Int16((u & 0x70) >> 4)
        return u & 0x80 != 0 ? (0x84 - t) : (t - 0x84)
    }
}

/// Toca PCM 16 bits mono. Só uma câmera toca por vez (AudioFocus).
/// Roda numa fila própria: quem chama (a fila da rede, a mesma que monta o vídeo) nunca espera pelo áudio do
/// Mac, e o som atrasado é descartado para não acumular (o vídeo ao vivo não trava nem fica fora de sincronia).
final class AudioOutput: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let queue = DispatchQueue(label: "vmsnext.audio.output", qos: .userInitiated)
    // Acessados só na fila.
    private var format: AVAudioFormat?
    private var started = false
    /// Amostras agendadas e ainda não tocadas.
    private var pending = 0
    private var configObserver: NSObjectProtocol?

    /// Ao vivo: mais que isto na fila (em segundos) e o pedaço novo é descartado. nil = toca tudo (reprodução).
    private let maxBacklog: Double?

    init(maxBacklog: Double? = nil) {
        self.maxBacklog = maxBacklog
        // Troca de saída (fone, AirPods, monitor): o motor para sozinho; religa no próximo pedaço.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.queue.async { self?.stopOnQueue() }
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    func play(_ samples: [Int16], sampleRate: Double) {
        guard !samples.isEmpty else { return }
        queue.async { [self] in playOnQueue(samples, sampleRate: sampleRate) }
    }

    func stop() {
        queue.async { [self] in stopOnQueue() }
    }

    private func playOnQueue(_ samples: [Int16], sampleRate: Double) {
        if format?.sampleRate != sampleRate {
            stopOnQueue()
            format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
        }
        guard let format else { return }
        if !started {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            do {
                try engine.start()
            } catch {
                engine.detach(player)
                return
            }
            player.play()
            started = true
            pending = 0
        }
        if let maxBacklog, Double(pending) > sampleRate * maxBacklog { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() { channel[index] = Float(sample) / 32768 }
        let count = samples.count
        pending += count
        player.scheduleBuffer(buffer) { [weak self] in
            self?.queue.async { self?.pending = max((self?.pending ?? 0) - count, 0) }
        }
    }

    private func stopOnQueue() {
        pending = 0
        guard started else { return }
        player.stop()
        engine.stop()
        engine.detach(player)
        started = false
    }
}

/// Qual fonte (câmera ao vivo ou player) está com o som ligado. Ligar uma desliga a anterior.
@MainActor
final class AudioFocus: ObservableObject {
    static let shared = AudioFocus()

    @Published private(set) var owner: UUID?

    /// Quantos botões de som estão na tela por fonte (as duas metades de um split usam o mesmo id).
    private var buttons: [UUID: Int] = [:]
    /// Câmera de cada fonte ao vivo: o som acompanha a câmera quando a qualidade da imagem muda (HD ↔ SD).
    private var cameras: [UUID: UUID] = [:]
    /// Câmera cujo som estava ligado quando o vídeo dela saiu da tela (troca de qualidade): o vídeo novo só
    /// mostra o botão quando o áudio dele chega, então o som espera um pouco por ele.
    private var handoff: (camera: UUID, until: Date)?

    /// Um botão de som apareceu. Se o som está ligado em outro vídeo da mesma câmera (outra qualidade),
    /// passa para este: o áudio vem sempre do vídeo que está na tela, nunca dos dois ao mesmo tempo.
    func buttonAppeared(_ id: UUID, camera: UUID? = nil) {
        buttons[id, default: 0] += 1
        guard let camera else { return }
        cameras[id] = camera
        if let owner, owner != id, cameras[owner] == camera {
            self.owner = id
        } else if owner == nil, let handoff, handoff.camera == camera, handoff.until > Date() {
            owner = id
            self.handoff = nil
        }
    }

    /// Só solta o som quando o último botão dessa fonte sai da tela; se ainda há outro vídeo da mesma
    /// câmera na tela (ex.: a miniatura depois de fechar a câmera expandida), o som passa para ele.
    func buttonDisappeared(_ id: UUID) {
        let count = max((buttons[id] ?? 1) - 1, 0)
        buttons[id] = count == 0 ? nil : count
        guard count == 0 else { return }
        let camera = cameras.removeValue(forKey: id)
        guard owner == id else { return }
        if let camera, let next = cameras.first(where: { $0.value == camera && buttons[$0.key] != nil })?.key {
            owner = next
        } else {
            owner = nil
            if let camera { handoff = (camera, Date().addingTimeInterval(10)) }
        }
    }

    func take(_ id: UUID) {
        owner = id
        handoff = nil
    }

    func release(_ id: UUID) {
        if owner == id { owner = nil }
    }

    func toggle(_ id: UUID) {
        handoff = nil
        owner = owner == id ? nil : id
    }
}
