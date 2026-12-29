import SwiftUI

/// Enquanto o usuário arrasta a barra de tempo, ela mostra `position` em vez do relógio.
final class ScrubState: ObservableObject {
    @Published var scrubbing = false
    @Published var position: Double = 0
}

/// Barra de tempo na base da imagem: tempo decorrido, buffer e duração; embaixo, o trilho (vermelho no que já tocou, cinza-claro no que já chegou).
/// Clicar ou arrastar mostra o ponto na hora e o vídeo pula ao soltar. Tocando, continua tocando; pausado, continua pausado.
struct TimeBar: View {
    /// Altura dos horários e do trilho (sem o degradê de cima): o que os avisos e o zoom precisam deixar livre.
    static let contentHeight: CGFloat = 40

    @ObservedObject var player: RecordingPlayer
    /// Relógio e buffer: só esta barra se redesenha com eles.
    @ObservedObject var progress: PlaybackProgress
    @StateObject private var scrub = ScrubState()
    @StateObject private var hover = HoverFlag()
    @StateObject private var railFrame = BubbleFrame()
    @Environment(\.previewBubble) private var bubble
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: TimeInterval { scrub.scrubbing ? scrub.position : player.position }
    /// Até onde o arquivo já chegou (nunca atrás da posição).
    private var buffered: TimeInterval { max(player.bufferedEnd, player.position) }

    var body: some View {
        VStack(spacing: Space.xs) {
            times
            rail
        }
        .padding(.top, 34)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.73)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
    }

    private var times: some View {
        let percent = player.duration > 0 ? Int(min(buffered / player.duration, 1) * 100) : 0
        let time = Self.timeText(buffered)
        return HStack(spacing: Space.s) {
            Text(Self.timeText(shown))
                .font(.system(size: 13, weight: .semibold))
                .help("Tempo dentro do vídeo")
            Spacer(minLength: Space.s)
            if player.isLocal {
                localSize
            } else {
                Text(player.waiting ? String(localized: "Carregando \(time) · \(percent)%")
                                    : String(localized: "Buffer \(time) · \(percent)%"))
                    .foregroundStyle(.white.opacity(0.87))
                    .help(player.wholeReceived ? String(localized: "Vídeo inteiro já recebido")
                                               : String(localized: "Parte já recebida do equipamento"))
            }
            Rectangle().fill(.white.opacity(0.33)).frame(width: 1, height: 13)
            Text(Self.timeText(player.duration))
                .font(.system(size: 13, weight: .semibold))
                .help("Duração do vídeo")
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.horizontal, Space.m)
    }

    /// No lugar do buffer, com a cópia do Mac: o ícone do disco e o tamanho do arquivo.
    private var localSize: some View {
        let size = player.fileMB.map { "\($0.formatted(.number.precision(.fractionLength(1)))) MB" } ?? ""
        return HStack(spacing: Space.xs) {
            Image(systemName: "internaldrive.fill")
            Text(size)
        }
        .foregroundStyle(.white.opacity(0.87))
        .help("Tocando a cópia salva no Mac")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Tocando a cópia salva no Mac"))
        .accessibilityValue(size)
    }

    private var rail: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let duration = max(player.duration, 1)
            let x = { (seconds: TimeInterval) in CGFloat(min(max(seconds / duration, 0), 1)) * width }
            let thick: CGFloat = hover.on || scrub.scrubbing ? 9 : 5
            let received = x(player.bufferedStart)
            // A bolinha é o mais alto: o trilho fica no meio dela, fino ou grosso.
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.28))
                    Rectangle().fill(.white.opacity(0.7))
                        .frame(width: max(x(buffered) - received, 0))
                        .offset(x: received)
                    Rectangle().fill(Theme.played).frame(width: x(shown))
                }
                .frame(width: width, height: thick)
                .clipped()
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: thick)
                Circle().fill(Theme.played)
                    .frame(width: 12, height: 12)
                    .offset(x: min(max(x(shown), 6), max(width - 6, 6)) - 6)
            }
            .frame(width: width, height: proxy.size.height, alignment: .bottomLeading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    scrub.position = point(value.location.x, width: width)
                    scrub.scrubbing = true
                    // Só a cópia do Mac mostra o quadro durante o arrasto; no equipamento, o balão acompanha.
                    player.scrub(to: scrub.position)
                    if player.isLocal { bubble?.hide() } else { showPreview(at: value.location.x, width: width) }
                }
                .onEnded { value in
                    // O salto põe o relógio no ponto já: a bolinha não volta.
                    player.seek(to: point(value.location.x, width: width))
                    scrub.scrubbing = false
                    bubble?.hide()
                })
            .onContinuousHover { phase in
                switch phase {
                case let .active(location): if !scrub.scrubbing { showPreview(at: location.x, width: width) }
                case .ended: bubble?.hide()
                }
            }
        }
        .frame(height: 18)
        .readBubbleFrame { railFrame.rect = $0 }
        .onHover { hover.on = $0 }
        .onDisappear { bubble?.hide() }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Posição no vídeo"))
        .accessibilityValue(String(localized: "\(Self.timeText(shown)) de \(Self.timeText(player.duration))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: player.skip(by: 10)
            case .decrement: player.skip(by: -10)
            @unknown default: break
            }
        }
    }

    /// Balão acima do ponto `x` do trilho.
    private func showPreview(at x: CGFloat, width: CGFloat) {
        guard let recording = player.recording else { return }
        let anchor = CGPoint(x: railFrame.rect.minX + min(max(x, 0), width), y: railFrame.rect.minY)
        bubble?.show(at: anchor, time: recording.begin.addingTimeInterval(point(x, width: width)),
                     recording: recording, camera: player.camera)
    }

    /// Momento do ponto `x` do trilho, no mesmo limite do salto (até 1 s antes do fim).
    private func point(_ x: CGFloat, width: CGFloat) -> TimeInterval {
        let fraction = width > 0 ? Double(min(max(x / width, 0), 1)) : 0
        return min(fraction * player.duration, max(player.duration - 1, 0))
    }

    private static func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
