import AppKit
import SwiftUI

extension Recording.Kind {
    /// Cor de cada tipo, na linha do tempo, na legenda e na lista.
    var color: Color {
        switch self {
        case .alarm: return .red
        case .motion: return .orange
        case .manual: return .purple
        case .regular: return .teal
        case .other: return .gray
        }
    }

    /// Ícone de cada tipo, na linha do tempo e na etiqueta do vídeo.
    var icon: String {
        switch self {
        case .alarm: return "light.beacon.max"
        case .motion: return "figure.run"
        case .regular: return "record.circle"
        case .manual, .other: return "video"
        }
    }

    /// Ordem das faixas: o que mais interessa (alarme) em cima.
    static let timelineOrder: [Recording.Kind] = [.alarm, .motion, .manual, .regular, .other]
}

/// Posição do mouse sobre a linha do tempo (ObservableObject no lugar de @State, que precisa do Xcode).
final class TimelineHover: ObservableObject {
    @Published var x: CGFloat?
    /// Arrastando a linha do tempo ampliada para os lados: onde o mouse estava e se já virou arrasto.
    var dragX: CGFloat?
    var panning = false
    /// Faixa (ou régua) sob o mouse, para refazer o balão quando o zoom muda com o mouse parado.
    var target: (rowID: String?, x: CGFloat, width: CGFloat)?
    /// Onde a linha do tempo fica no espaço do balão.
    var frame = CGRect.zero
}

/// Parte do dia mostrada na linha do tempo (zoom). Compartilhada pelas linhas dos canais do NVR.
@MainActor
final class TimelineZoom: ObservableObject {
    static let day: TimeInterval = 86_400
    static let minimumSpan: TimeInterval = 10 * 60

    /// Início e duração da janela visível, em segundos desde a meia-noite.
    @Published private(set) var start: TimeInterval = 0
    @Published private(set) var span: TimeInterval = day

    /// Os zooms prontos: 24 h, 6 h, 1 h e 15 min.
    static let presets: [TimeInterval] = [day, 6 * 3600, 3600, 15 * 60]

    var isZoomed: Bool { span < Self.day - 1 }
    var atStart: Bool { start <= 0.5 }
    var atEnd: Bool { start + span >= Self.day - 0.5 }
    var end: TimeInterval { start + span }

    /// Amplia (fator > 1) ou reduz mantendo parado o ponto `anchor` (0…1 da largura).
    func zoom(by factor: Double, anchor: Double = 0.5) {
        let newSpan = min(max(span / factor, Self.minimumSpan), Self.day)
        let pivot = start + span * anchor
        set(start: pivot - newSpan * anchor, span: newSpan)
    }

    func pan(by seconds: TimeInterval) { set(start: start + seconds, span: span) }

    /// Mostra uma janela deste tamanho com o momento no meio, sem passar das pontas do dia.
    func show(span newSpan: TimeInterval, around second: TimeInterval) {
        let clamped = min(max(newSpan, Self.minimumSpan), Self.day)
        clickTarget = nil
        set(start: second - clamped / 2, span: clamped)
    }

    /// Onde a agulha estava no último aviso: só segue a agulha quando ela sai sozinha da janela (o vídeo andou),
    /// não quando o usuário arrastou a linha para outra hora.
    private var lastNeedle: TimeInterval?

    /// Para onde um clique vai fazer a agulha saltar (pode ser o começo do trecho, fora da janela).
    private var clickTarget: TimeInterval?

    /// A agulha vai saltar para `second` por um clique: a janela não anda, para o 2º clique no mesmo lugar cair no mesmo
    /// horário. nil esquece (outro pedido de vídeo).
    func expectClick(at second: TimeInterval?) { clickTarget = second }

    /// Mantém o momento à vista (a agulha saiu da janela ampliada).
    func reveal(_ second: TimeInterval) {
        defer { lastNeedle = second }
        if let target = clickTarget {
            // Chegou aonde o clique mandou: daqui em diante a agulha já está fora (ou dentro) como qualquer outra.
            if abs(second - target) < 30 {
                clickTarget = nil
                return
            }
            // O vídeo anterior ainda andando. Um salto para outro lugar é outro pedido: o aviso não vale mais.
            if let last = lastNeedle, abs(second - last) < 30 { return }
            clickTarget = nil
        }
        guard isZoomed, second < start || second > end else { return }
        // A agulha estava à vista e saiu (ou deu um salto): acompanha. Já estava fora: o usuário está olhando outra hora.
        if let last = lastNeedle, last < start || last > end, abs(second - last) < 30 { return }
        set(start: second - span * 0.25, span: span)
    }

    private func set(start: TimeInterval, span: TimeInterval) {
        self.span = span
        self.start = min(max(start, 0), Self.day - span)
    }
}

/// Recebe a roda do mouse sobre a linha do tempo sem roubar cliques e o passar do mouse (só responde a rolagem).
struct TimelineScrollCatcher: NSViewRepresentable {
    /// Sobre as faixas dos canais que rolam: a roda na vertical passa para a lista (com ⌘, continua dando zoom).
    var passesVertical = false
    let onScroll: (_ deltaX: CGFloat, _ deltaY: CGFloat, _ fractionX: CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onScroll = onScroll
        view.passesVertical = passesVertical
    }

    final class CatcherView: NSView {
        var onScroll: ((CGFloat, CGFloat, CGFloat) -> Void)?
        var passesVertical = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.type == .scrollWheel else { return nil }
            if passesVertical, !event.modifierFlags.contains(.command),
               abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) { return nil }
            return super.hitTest(point)
        }

        override func scrollWheel(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let fraction = bounds.width > 0 ? min(max(point.x / bounds.width, 0), 1) : 0.5
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 8
            onScroll?(event.scrollingDeltaX * scale, event.scrollingDeltaY * scale, fraction)
        }
    }
}

/// Uma faixa da linha do tempo: um tipo de gravação ou, no NVR inteiro, um canal com todos os tipos.
struct TimelineRow: Identifiable {
    /// nil = faixa de um canal do NVR.
    let kind: Recording.Kind?
    /// Canal da faixa (só no NVR inteiro).
    var channel: Camera? = nil
    let recordings: [Recording]
    /// Arquivos com tag: ganham uma marquinha em cima do trecho.
    var tagged: Set<String> = []
    /// Arquivos já baixados no Mac: ✓ verde ou, sem espaço para ele, contorno.
    var downloaded: Set<String> = []
    /// Instantes marcados com tag.
    var moments: [TagMoment] = []

    var id: String { channel?.id.uuidString ?? "kind-\(kind?.rawValue ?? "")" }
}

/// Linha do tempo do dia: a coluna com os nomes, a régua e as faixas. Passar o mouse mostra a hora; clicar toca a
/// partir dali. Uma linha marca onde o vídeo está, com a hora no alto.
struct RecordingTimeline: View {
    static let labelWidth: CGFloat = 118
    private static let rulerHeight: CGFloat = 26
    /// Lado do quadrado da marca de tag (o que se vê e onde o clique vale).
    static let markSize: CGFloat = 14

    let day: Date
    let rows: [TimelineRow]
    /// Câmera das faixas por tipo (no NVR inteiro, cada faixa tem o seu canal).
    var camera: Camera? = nil
    let rowHeight: CGFloat
    /// Altura máxima das faixas; acima disso elas rolam e a régua fica parada (canais do NVR).
    var maxRowsHeight: CGFloat = .infinity
    @ObservedObject var zoom: TimelineZoom
    /// Momento do vídeo que está tocando. Só a agulha o observa.
    let playhead: PlaybackProgress.Second
    /// Horário do alerta aberto pelo ▶: marca vermelha com sino.
    var alarm: Date? = nil
    /// Trecho que está tocando: ganha contorno.
    var playing: Recording.ID? = nil
    /// Tipo do vídeo tocando: as outras faixas ficam apagadas, para saber qual está tocando.
    var activeKind: Recording.Kind? = nil
    /// Tipo que anterior e próximo seguem (nome da faixa destacado).
    var filterKind: Recording.Kind? = nil
    /// Canal escolhido no NVR inteiro.
    var chosenChannel: Camera.ID? = nil
    /// Em fotos, o nome da faixa não é botão: anterior e próximo passam por todas.
    var photos = false
    /// Marca de tag: clique e "Tirar esta marca" (`channel`: o canal da faixa, no NVR inteiro).
    var onPlayMoment: (_ moment: TagMoment, _ channel: Camera?) -> Void = { _, _ in }
    var onRemoveMoment: (_ moment: TagMoment, _ channel: Camera?) -> Void = { _, _ in }
    var onToggleKind: (Recording.Kind) -> Void = { _ in }
    var onChooseChannel: (Camera.ID) -> Void = { _ in }
    /// Mostra a dica do 2º clique sobre este ponto; `saved`: o arquivo está no Mac.
    var secondClickHint: (_ recording: Recording, _ camera: Camera, _ saved: Bool, _ point: Date) -> Bool = { _, _, _, _ in false }
    /// Clique: o momento, a faixa clicada (nil na régua) e quantos segundos valem ~8 px, para acertar trechos curtos
    /// (um movimento de poucos segundos) sem precisar de mira perfeita.
    let onSelect: (Date, TimelineRow?, TimeInterval) -> Void

    @StateObject private var hover = TimelineHover()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.previewBubble) private var bubble

    private var dayStart: Date { Calendar.current.startOfDay(for: day) }
    private var rowsHeight: CGFloat { CGFloat(rows.count) * (rowHeight + 1) - 1 }
    private var scrolls: Bool { rowsHeight > maxRowsHeight }
    private var shownRowsHeight: CGFloat { scrolls ? maxRowsHeight.rounded(.down) : rowsHeight }

    var body: some View {
        VStack(spacing: 0) {
            ruler
            Divider()
            if scrolls {
                ScrollViewReader { reader in
                    ScrollView { lanes }
                        .scrollIndicators(.never)
                        .frame(height: shownRowsHeight)
                        // O canal escolhido fica à vista, inclusive ao abrir.
                        .onChange(of: chosenChannel, initial: true) {
                            guard let chosenChannel else { return }
                            DispatchQueue.main.async { reader.scrollTo(chosenChannel.uuidString) }
                        }
                }
            } else {
                lanes
            }
        }
        .background(Theme.background)
        .overlay { marks.padding(.leading, Self.labelWidth).allowsHitTesting(false) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.stroke))
        .onContinuousHover { phase in
            switch phase {
            case let .active(point): hover.x = point.x >= Self.labelWidth ? point.x - Self.labelWidth : nil
            case .ended: hover.x = nil
            }
        }
        .readBubbleFrame { hover.frame = $0 }
        .onChange(of: [zoom.start, zoom.span]) { showPreview() }
        .onDisappear { endPreview() }
    }

    // MARK: - Prévia

    private func previewHover(_ phase: HoverPhase, row: TimelineRow?, width: CGFloat) {
        switch phase {
        case let .active(point):
            hover.target = (row?.id, point.x, width)
            showPreview()
        case .ended:
            // Ao passar de uma faixa para outra, a nova pode avisar antes da saída da velha.
            if hover.target?.rowID == row?.id { endPreview() }
        }
    }

    private func endPreview() {
        hover.target = nil
        bubble?.hide()
    }

    /// Balão acima da linha do tempo, para não esconder faixa nenhuma.
    private func showPreview() {
        guard !hover.panning, let target = hover.target else { return }
        let row = rows.first { $0.id == target.rowID }
        // Na régua: o que um clique tocaria; no NVR inteiro, do canal escolhido.
        let chosen = row ?? rows.first { $0.channel != nil && $0.channel?.id == chosenChannel }
        let date = time(at: target.x, width: target.width)
        let match = Self.hovered(at: date, in: chosen?.recordings ?? rows.flatMap(\.recordings), kind: row?.kind,
                                 tolerance: zoom.span * 8 / Double(max(target.width, 1)))
        let owner = chosen?.channel ?? camera
        var hint: String?
        if let match, !match.isPhoto, let owner {
            let saved = rows.contains { ($0.channel?.id ?? camera?.id) == owner.id && $0.downloaded.contains(match.fileName) }
            if secondClickHint(match, owner, saved, RecordingSequence.start(of: match, at: date)) {
                hint = String(localized: "Clique de novo para ir a este ponto")
            }
        }
        bubble?.show(at: CGPoint(x: hover.frame.minX + Self.labelWidth + target.x, y: hover.frame.minY),
                     time: date, recording: match, camera: owner, hint: hint)
    }

    /// A gravação que um clique tocaria, se ela está mesmo sob o mouse (o clique num vão pula para a próxima).
    static func hovered(at date: Date, in list: [Recording], kind: Recording.Kind?,
                        tolerance: TimeInterval) -> Recording? {
        let slack = kind == nil ? tolerance : tolerance * 3
        guard let match = RecordingSequence.recording(at: date, in: list, preferring: kind, tolerance: tolerance),
              match.begin.addingTimeInterval(-slack) <= date, date <= match.end.addingTimeInterval(slack)
        else { return nil }
        return match
    }

    // MARK: - Régua e faixas

    private var ruler: some View {
        HStack(spacing: 0) {
            Theme.surface
                .frame(width: Self.labelWidth)
                .overlay(alignment: .trailing) { Theme.stroke.frame(width: 1) }
            GeometryReader { proxy in
                let width = proxy.size.width
                Canvas { context, size in drawRuler(context, size: size) }
                    .overlay { scrollCatcher(width: width, passesVertical: false) }
                    .contentShape(Rectangle())
                    .gesture(dragGesture(width: width, row: nil))
                    .onContinuousHover { previewHover($0, row: nil, width: width) }
            }
        }
        .frame(height: Self.rulerHeight)
        .accessibilityHidden(true)
    }

    private var lanes: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Divider() }
                lane(row).id(row.id)
            }
        }
    }

    private func lane(_ row: TimelineRow) -> some View {
        let chosen = row.channel != nil && row.channel?.id == chosenChannel
        // Tocando um canal: os outros ficam apagados. Tocando um tipo: as outras faixas também.
        let opacity: Double = row.channel != nil
            ? (chosen || playing == nil ? 1 : 0.45)
            : (activeKind == nil || row.kind == activeKind ? 1 : 0.3)
        return HStack(spacing: 0) {
            label(row, chosen: chosen)
                .frame(width: Self.labelWidth)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .trailing) { Theme.stroke.frame(width: 1) }
            GeometryReader { proxy in
                let width = proxy.size.width
                let shown = shownMoments(row, width: width)
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in draw(row, chosen: chosen, in: context, size: size) }
                        .accessibilityElement()
                        .accessibilityLabel(String(localized: "Linha do tempo das gravações"))
                        .accessibilityValue(summary(of: row))
                    ForEach(shown, id: \.moment.id) { mark in
                        momentMark(mark.moment, channel: row.channel)
                            .position(x: mark.x, y: Self.markCenterY(laneHeight: proxy.size.height))
                    }
                }
                // A roda do mouse por cima de tudo (só pega rolagem) e um gesto só para a faixa e as marcas:
                // arrastar a partir de uma marca também anda na linha do tempo.
                .overlay { scrollCatcher(width: width, passesVertical: scrolls) }
                .contentShape(Rectangle())
                .gesture(dragGesture(width: width, row: row) { point in
                    guard let index = Self.markIndex(at: point, marks: shown.map(\.x),
                                                     laneHeight: proxy.size.height) else { return false }
                    onPlayMoment(shown[index].moment, row.channel)
                    return true
                })
                .onContinuousHover { previewHover($0, row: row, width: width) }
            }
            .opacity(opacity)
        }
        .frame(height: rowHeight)
        .background(chosen ? Theme.accent.opacity(0.09) : .clear)
    }

    @ViewBuilder
    private func label(_ row: TimelineRow, chosen: Bool) -> some View {
        if let channel = row.channel {
            Button {
                onChooseChannel(channel.id)
            } label: {
                Text(channel.name)
                    .font(.caption.weight(chosen ? .semibold : .medium))
                    .foregroundStyle(chosen ? Theme.accent : .secondary)
                    .lineLimit(1)
                    .padding(.horizontal, Space.s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(Theme.surface.opacity(chosen ? 0 : 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Escolher \(channel.name): a lista de arquivos, as setas e o download passam a ser deste canal")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        } else if let kind = row.kind {
            if photos {
                kindLabel(kind, icon: "camera", selected: false)
            } else {
                let selected = filterKind == kind
                let help = selected
                    ? String(localized: "Anterior e próximo seguem \(kind.label). Clique para desligar.")
                    : String(localized: "Fazer anterior e próximo seguirem \(kind.label)")
                Button {
                    onToggleKind(kind)
                } label: {
                    kindLabel(kind, icon: kind.icon, selected: selected)
                }
                .buttonStyle(.plain)
                .help(help)
                .accessibilityLabel(kind.label)
                .accessibilityHint(help)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func kindLabel(_ kind: Recording.Kind, icon: String, selected: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(kind.color)
                .frame(width: 16)
            Text(kind.label)
                .font(AppFont.body.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(selected ? kind.color.opacity(0.14) : .clear)
        .background(Theme.surface)
        .contentShape(Rectangle())
    }

    // MARK: - Marcas de tag

    /// Centro da marca na altura da faixa: um pouco abaixo do meio, sem cobrir o losango das tags.
    static func markCenterY(laneHeight: CGFloat) -> CGFloat {
        min(laneHeight / 2 + 2, laneHeight - markSize / 2)
    }

    /// A marca sob o ponto; sobrepostas, a de cima (a última desenhada). nil = clique fora delas.
    static func markIndex(at point: CGPoint, marks: [CGFloat], laneHeight: CGFloat) -> Int? {
        let half = markSize / 2
        guard abs(point.y - markCenterY(laneHeight: laneHeight)) <= half else { return nil }
        return marks.lastIndex { abs(point.x - $0) <= half }
    }

    /// As marcas dentro da parte à vista, com o lugar de cada uma.
    private func shownMoments(_ row: TimelineRow, width: CGFloat) -> [(moment: TagMoment, x: CGFloat)] {
        row.moments.compactMap { moment in
            position(of: moment.date, width: width).map { (moment: moment, x: $0) }
        }
    }

    /// O clique vem do gesto da faixa; aqui ficam o desenho, a dica, o botão direito e o VoiceOver.
    private func momentMark(_ moment: TagMoment, channel: Camera?) -> some View {
        Image(systemName: "mappin")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Theme.accent)
            .frame(width: Self.markSize, height: Self.markSize)
            .background(Circle().fill(Theme.surface))
            .contentShape(Rectangle())
            .help(moment.title)
            .contextMenu {
                Button("Tirar esta marca") { onRemoveMoment(moment, channel) }
            }
            .accessibilityElement()
            .accessibilityLabel(moment.title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onPlayMoment(moment, channel) }
            .accessibilityAction(named: Text("Tirar esta marca")) { onRemoveMoment(moment, channel) }
    }

    // MARK: - Mouse

    /// `onMark`: chamado no clique; true = o ponto era de uma marca, que já tratou dele.
    private func dragGesture(width: CGFloat, row: TimelineRow?,
                             onMark: @escaping (CGPoint) -> Bool = { _ in false }) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                // Ampliada: arrastar para os lados anda na linha do tempo (sem precisar de roda lateral).
                guard zoom.isZoomed else { return }
                if !hover.panning, abs(value.translation.width) > 5 {
                    hover.panning = true
                    hover.dragX = value.startLocation.x
                    bubble?.hide()
                }
                guard hover.panning, let last = hover.dragX else { return }
                zoom.pan(by: -Double(value.location.x - last) / Double(max(width, 1)) * zoom.span)
                hover.dragX = value.location.x
            }
            .onEnded { value in
                defer { hover.panning = false; hover.dragX = nil }
                guard !hover.panning, !onMark(value.startLocation) else { return }
                onSelect(time(at: value.location.x, width: width), row, zoom.span * 8 / Double(max(width, 1)))
                // Logo depois do 1º clique, com o mouse parado, a dica do 2º já aparece.
                showPreview()
            }
    }

    private func scrollCatcher(width: CGFloat, passesVertical: Bool) -> some View {
        TimelineScrollCatcher(passesVertical: passesVertical) { dx, dy, fraction in
            if abs(dx) > abs(dy) {
                zoom.pan(by: -Double(dx) / Double(max(width, 1)) * zoom.span)
            } else if dy != 0 {
                zoom.zoom(by: pow(1.01, Double(dy)), anchor: Double(fraction))
            }
        }
    }

    // MARK: - Desenho

    private func x(for second: TimeInterval, width: CGFloat) -> CGFloat {
        CGFloat((second - zoom.start) / zoom.span) * width
    }

    private func draw(_ row: TimelineRow, chosen: Bool, in context: GraphicsContext, size: CGSize) {
        let merged = row.channel != nil
        let inset: CGFloat = merged ? (size.height < 24 ? 4 : 6) : 5
        for recording in row.recordings {
            let start = max(recording.begin.timeIntervalSince(dayStart), 0)
            let end = min(recording.end.timeIntervalSince(dayStart), TimelineZoom.day)
            guard end >= start, end >= zoom.start, start <= zoom.end else { continue }
            let color = recording.kind.color
            let x0 = x(for: start, width: size.width)
            // Fotos (início = fim) e trechos curtos ficam com pelo menos 3 px.
            let rect = CGRect(x: x0, y: inset, width: max(x(for: end, width: size.width) - x0, 3),
                              height: size.height - 2 * inset)
            let thin = !merged && rect.width < 8
            let shape = Path(roundedRect: rect, cornerRadius: merged ? 2 : (thin ? 1.5 : 4))
            let isPlaying = recording.id == playing && (!merged || chosen)
            if merged {
                context.fill(shape, with: .color(color.opacity(0.78)))
            } else if thin {
                context.fill(shape, with: .color(color))
            } else {
                // Fundo suave da cor do tipo e um risco cheio embaixo.
                context.fill(shape, with: .color(color.opacity(isPlaying ? 0.45 : 0.25)))
                var clipped = context
                clipped.clip(to: shape)
                let stripe: CGFloat = isPlaying ? 4 : 3
                clipped.fill(Path(CGRect(x: rect.minX, y: rect.maxY - stripe, width: rect.width, height: stripe)),
                             with: .color(color))
            }
            if row.downloaded.contains(recording.fileName) {
                if !merged, rect.width >= 22 {
                    let badge = CGRect(x: rect.maxX - 16, y: rect.minY + 2, width: 14, height: 14)
                    context.fill(Path(roundedRect: badge, cornerRadius: 4), with: .color(Theme.success))
                    context.draw(Text(Image(systemName: "checkmark")).font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white), at: CGPoint(x: badge.midX, y: badge.midY))
                } else {
                    context.stroke(shape, with: .color(merged ? .primary : Theme.success), lineWidth: 1.5)
                }
            }
            if isPlaying { context.stroke(shape, with: .color(.primary), lineWidth: 1.5) }
            if row.tagged.contains(recording.fileName) {
                // Marquinha de tag: um losango azul em cima do trecho, com borda para destacar da cor da faixa.
                let mid = rect.midX
                var diamond = Path()
                diamond.move(to: CGPoint(x: mid, y: rect.minY - 4))
                diamond.addLine(to: CGPoint(x: mid + 5, y: rect.minY + 2))
                diamond.addLine(to: CGPoint(x: mid, y: rect.minY + 8))
                diamond.addLine(to: CGPoint(x: mid - 5, y: rect.minY + 2))
                diamond.closeSubpath()
                context.fill(diamond, with: .color(Theme.accent))
                context.stroke(diamond, with: .color(.white), lineWidth: 1.5)
            }
        }
    }

    /// Régua: o passo das marcas acompanha o zoom (de 2 h no dia inteiro até 1 min bem ampliado).
    private func drawRuler(_ context: GraphicsContext, size: CGSize) {
        let width = size.width
        let steps: [TimeInterval] = [60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 14400]
        // Números com pelo menos ~70 px entre eles; marcas menores a cada metade (ou quarto) do passo.
        let labelStep = steps.first { CGFloat($0 / zoom.span) * width >= 70 } ?? 14400
        let tickStep = steps.last { $0 <= labelStep / 2 && CGFloat($0 / zoom.span) * width >= 12 } ?? labelStep
        var second = (zoom.start / tickStep).rounded(.down) * tickStep
        while second <= zoom.end + 0.5 {
            let x = x(for: second, width: width)
            let major = second.truncatingRemainder(dividingBy: labelStep) == 0
            if x >= -0.5, x <= width + 0.5 {
                context.fill(Path(CGRect(x: x, y: size.height - (major ? 9 : 5), width: 1, height: major ? 9 : 5)),
                             with: .color(.secondary.opacity(major ? 0.6 : 0.35)))
                if major, second < TimelineZoom.day {
                    let total = Int(second)
                    let label = Text(String(format: "%02d:%02d", total / 3600, (total % 3600) / 60))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    let fits = x + 40 <= width
                    context.draw(label, at: CGPoint(x: fits ? x + 5 : x - 4, y: size.height - 4),
                                 anchor: fits ? .bottomLeading : .bottomTrailing)
                }
            }
            second += tickStep
        }
    }

    // MARK: - Marcas por cima

    /// Onde cai um momento na parte à vista; nil se for de outro dia ou estiver fora dela.
    private func position(of date: Date?, width: CGFloat) -> CGFloat? {
        guard let date, Calendar.current.isDate(date, inSameDayAs: day) else { return nil }
        let x = x(for: date.timeIntervalSince(dayStart), width: width)
        return x >= 0 && x <= width ? x : nil
    }

    /// Por cima da régua e das faixas: o que ainda não aconteceu, o alerta, a agulha e o risco sob o mouse.
    private var marks: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack(alignment: .topLeading) {
                if Calendar.current.isDateInToday(day) {
                    TimelineView(.everyMinute) { timeline in
                        Canvas { context, size in drawFuture(from: timeline.date, in: context, size: size) }
                    }
                    .frame(height: max(height - Self.rulerHeight - 1, 0))
                    .offset(y: Self.rulerHeight + 1)
                }
                if let alarm, let x = position(of: alarm, width: width) {
                    Rectangle()
                        .fill(Color.red.opacity(0.8))
                        .frame(width: 2, height: max(height - Self.rulerHeight + 2, 0))
                        .offset(x: x - 1, y: Self.rulerHeight - 2)
                    Image(systemName: "bell.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Circle().fill(Color.red))
                        .frame(width: 16, height: 16)
                        .offset(x: x - 8, y: Self.rulerHeight - 14)
                        .help(String(localized: "Alerta às \(alarm.formatted(date: .omitted, time: .standard))"))
                }
                TimelineNeedle(second: playhead) { date in
                    if let x = position(of: date, width: width) {
                        needle(at: date, x: x, width: width, height: height)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: x)
                    }
                }
                if let x = hover.x {
                    hoverMarker(x: min(x, width), height: height)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }

    private func needle(at date: Date, x: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        // Perto da borda direita, a hora passa para o outro lado da agulha.
        let badge: CGFloat = 66
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Theme.accent)
                .frame(width: 2, height: height)
                .offset(x: x - 1)
            Text(Self.clockText(date))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: badge, height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accentFill))
                .offset(x: x + badge <= width ? x : x - badge, y: 3)
        }
    }

    /// Risco sob o mouse; a hora (e a imagem) vão no balão.
    private func hoverMarker(x: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(0.5))
            .frame(width: 1, height: max(height - Self.rulerHeight, 0))
            .offset(x: x, y: Self.rulerHeight)
    }

    /// Hachura leve de agora até o fim do dia.
    private func drawFuture(from now: Date, in context: GraphicsContext, size: CGSize) {
        guard Calendar.current.isDate(now, inSameDayAs: day) else { return }
        let start = max(x(for: now.timeIntervalSince(dayStart), width: size.width), 0)
        guard start < size.width else { return }
        var context = context
        context.clip(to: Path(CGRect(x: start, y: 0, width: size.width - start, height: size.height)))
        var lines = Path()
        var x = start - size.height
        while x < size.width {
            lines.move(to: CGPoint(x: x, y: size.height))
            lines.addLine(to: CGPoint(x: x + size.height, y: 0))
            x += 8
        }
        context.stroke(lines, with: .color(.primary.opacity(0.08)), lineWidth: 1)
    }

    // MARK: - Conversões

    private func time(at x: CGFloat, width: CGFloat) -> Date {
        let fraction = width > 0 ? min(max(x / width, 0), 1) : 0
        return dayStart.addingTimeInterval(min(zoom.start + Double(fraction) * zoom.span, 86_399))
    }

    /// Hora sempre em 24 h (HH:mm:ss), qualquer que seja o formato do sistema.
    static func clockText(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// Para o VoiceOver: o canal (no NVR) e quantos trechos de cada tipo.
    private func summary(of row: TimelineRow) -> String {
        let parts = Recording.Kind.timelineOrder.compactMap { kind -> String? in
            guard row.kind == nil || row.kind == kind else { return nil }
            let count = row.recordings.filter { $0.kind == kind }.count
            return count > 0 ? "\(kind.label): \(count)" : nil
        }
        let text = parts.isEmpty ? String(localized: "Nenhuma gravação neste dia.") : parts.joined(separator: ", ")
        return row.channel.map { "\($0.name). \(text)" } ?? text
    }
}

/// Desenha o que depende do segundo em que o vídeo está, sem redesenhar quem está em volta.
struct TimelineNeedle<Content: View>: View {
    @ObservedObject var second: PlaybackProgress.Second
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if let clock = second.clock { content(clock) }
    }
}
