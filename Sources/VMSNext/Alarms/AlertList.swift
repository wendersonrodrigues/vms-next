import SwiftUI

/// Alertas agrupados por período. As setas são as da própria `List`: nada de atalho global, que atrapalharia a busca.
struct AlertList: View {
    let groups: [AlertGroup]
    let shown: AlarmEvent.ID?
    let cameras: [Camera.ID: Camera]
    @ObservedObject var state: EventsUIState
    let actions: AlertActions
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: Binding(get: { shown }, set: { state.selected = $0 ?? state.selected })) {
                ForEach(groups) { group in
                    Section(group.title) {
                        ForEach(group.events) { event in
                            AlertRow(event: event,
                                     cameraName: event.cameraID.flatMap { cameras[$0]?.displayName } ?? event.cameraName)
                                .rowSelection(event.id == shown)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .focused($focused)
            // Vale para a linha clicada (o que o SwiftUI entrega), não para o alerta escolhido.
            .contextMenu(forSelectionType: AlarmEvent.ID.self) { ids in
                if let event = event(ids) {
                    AlertActionButtons(event: event, camera: event.cameraID.flatMap { cameras[$0] }, actions: actions)
                }
            } primaryAction: { ids in
                // Duplo clique e Return.
                if let event = event(ids), let camera = event.cameraID.flatMap({ cameras[$0] }) {
                    actions.onPlay(camera.id, event.date)
                }
            }
            .onChange(of: state.scrollTarget, initial: true) { _, target in
                guard let target else { return }
                // Na volta seguinte: ao abrir a tela, as linhas ainda não existem.
                Task {
                    proxy.scrollTo(target)
                    state.scrollTarget = nil
                }
            }
            // Não a cada vez que a lista reaparece: roubaria o foco das setas da lista de câmeras.
            .onChange(of: state.wantsFocus, initial: true) { _, wanted in
                guard wanted else { return }
                Task {
                    focused = true
                    state.wantsFocus = false
                }
            }
        }
    }

    private func event(_ ids: Set<AlarmEvent.ID>) -> AlarmEvent? {
        guard let id = ids.first else { return nil }
        return groups.lazy.flatMap(\.events).first { $0.id == id }
    }
}

/// Um alerta na lista: foto, título, hora, câmera, gravidade, nota e o que a IA viu.
private struct AlertRow: View {
    let event: AlarmEvent
    let cameraName: String

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            AlertThumbnail(event: event)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(event.title).font(AppFont.heading).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(event.date.formatted(date: .omitted, time: .standard))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: Space.s) {
                    Text(cameraName).foregroundStyle(.secondary).lineLimit(1)
                    AlertSeverityLabel(severity: event.severity)
                    if event.note != nil {
                        Image(systemName: "note.text")
                            .help("Tem nota")
                            .accessibilityLabel("Tem nota")
                    }
                }
                .font(.caption)
                AlertFindings(event: event)
            }
        }
        .padding(.vertical, Space.xs)
    }
}

/// Ponto colorido e o nome da gravidade: a cor nunca é o único sinal.
struct AlertSeverityLabel: View {
    let severity: AlarmSeverity

    var body: some View {
        HStack(spacing: Space.xs) {
            Circle().fill(severity.color).frame(width: 7, height: 7)
            Text(severity.label)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Gravidade \(severity.label)"))
    }
}

/// O que a IA viu na foto, "Analisando…" e o aviso de provável falso alarme.
struct AlertFindings: View {
    let event: AlarmEvent
    /// No painel, o aviso de falso alarme explica o motivo.
    var detailed = false

    var body: some View {
        let chips = event.analysis?.chips ?? []
        if event.analyzing == true {
            HStack(spacing: Space.xs) {
                ProgressView().controlSize(.mini)
                Text("Analisando a foto…")
            }
            .font(.caption).foregroundStyle(.secondary)
        } else if !chips.isEmpty || event.probablyFalse {
            FlowLayout(spacing: Space.xs) {
                ForEach(chips, id: \.self) { chip in
                    Text(chip)
                        .padding(.horizontal, Space.s).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                if event.probablyFalse {
                    Text(detailed ? String(localized: "Provável falso alarme: a IA não achou pessoa, veículo nem animal")
                                  : String(localized: "Provável falso alarme"))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
    }
}

/// Foto pequena de um alerta (lista de Eventos e Início); só ela observa as fotos, para a tela não redesenhar quando
/// uma chega.
struct AlertThumbnail: View {
    let event: AlarmEvent
    var size = CGSize(width: 96, height: 54)
    @ObservedObject private var images = AlertImages.shared

    var body: some View {
        Color.primary.opacity(0.06)
            .overlay {
                if event.hasPhoto == true, let image = images.thumbnail(event.id) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else if event.analyzing == true {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: event.kind.icon).font(.title3).foregroundStyle(.secondary)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            .onChange(of: event.hasPhoto) { images.forget(event.id) }
            .accessibilityHidden(true)
    }
}
