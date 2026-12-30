import SwiftUI
import UniformTypeIdentifiers

/// O que se faz com um alerta: o mesmo no painel, no menu da linha e na foto ampliada.
@MainActor
struct AlertActions {
    let center: AlarmCenter
    let state: EventsUIState
    let onLive: (Camera.ID) -> Void
    /// Abre a gravação da câmera no momento do alerta.
    let onPlay: (Camera.ID, Date) -> Void

    static var missingCamera: String { String(localized: "Esta câmera não está mais na lista") }

    func save(_ event: AlarmEvent, cameraName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        let stamp = AppPreferences.stamp(event.date)
        panel.nameFieldStringValue = "\(cameraName) \(stamp).jpg".replacingOccurrences(of: "/", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.copyItem(at: AlarmPhotos.url(for: event.id), to: url)
    }
}

/// Os seis botões de um alerta, soltos: viram botões no painel e itens no menu de contexto.
struct AlertActionButtons: View {
    let event: AlarmEvent
    /// nil = a câmera não está mais na lista.
    let camera: Camera?
    let actions: AlertActions

    var body: some View {
        Button {
            if let camera { actions.onPlay(camera.id, event.date) }
        } label: {
            Label("Ver gravação", systemImage: "play.fill")
        }
        .buttonStyle(.appProminent)
        .disabled(camera == nil)
        .help(camera == nil ? AlertActions.missingCamera : String(localized: "Abrir a gravação no momento deste alerta"))
        Button {
            if let camera { actions.onLive(camera.id) }
        } label: {
            Label("Ao vivo", systemImage: "video")
        }
        .disabled(camera == nil)
        .help(camera == nil ? AlertActions.missingCamera : String(localized: "Abrir esta câmera ao vivo"))
        Button {
            actions.save(event, cameraName: camera?.displayName ?? event.cameraName)
        } label: {
            Label("Salvar foto…", systemImage: "square.and.arrow.down")
        }
        .disabled(event.hasPhoto != true)
        Button {
            actions.state.editingNote = event.id
        } label: {
            Label(event.note == nil ? String(localized: "Nota") : String(localized: "Editar nota"),
                  systemImage: event.note == nil ? "square.and.pencil" : "note.text")
        }
        snoozeMenu
        severityMenu
    }

    private var snoozeMenu: some View {
        let snoozed = camera.map { actions.center.isSnoozed($0.id, event.kind) } ?? false
        return Menu {
            if let camera {
                Section(String(localized: "Só \(event.kind.label)")) {
                    snoozeButtons(camera.id, kind: event.kind)
                }
                Section("Todos os alertas desta câmera") {
                    snoozeButtons(camera.id, kind: nil)
                }
            }
        } label: {
            MenuLabel(title: String(localized: "Soneca"), icon: snoozed ? "moon.zzz.fill" : "moon.zzz")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(camera == nil)
        .help(camera == nil ? AlertActions.missingCamera : String(localized: "Soneca: não avisar desta câmera por um tempo"))
    }

    @ViewBuilder
    private func snoozeButtons(_ cameraID: Camera.ID, kind: AlarmKind?) -> some View {
        let center = actions.center
        Button("15 minutos") { center.snooze(cameraID, kind: kind, until: Date().addingTimeInterval(15 * 60)) }
        Button("1 hora") { center.snooze(cameraID, kind: kind, until: Date().addingTimeInterval(3600)) }
        Button("8 horas") { center.snooze(cameraID, kind: kind, until: Date().addingTimeInterval(8 * 3600)) }
        Button("Até amanhã") {
            let tomorrow = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400)).addingTimeInterval(7 * 3600)
            center.snooze(cameraID, kind: kind, until: tomorrow)
        }
    }

    private var severityMenu: some View {
        Menu {
            ForEach(AlarmSeverity.allCases.reversed()) { severity in
                Button {
                    actions.center.setSeverity(severity, for: event.id)
                } label: {
                    if event.severity == severity { Label(severity.label, systemImage: "checkmark") } else { Text(severity.label) }
                }
            }
            if event.severityOverride != nil {
                Divider()
                Button("Voltar à automática") { actions.center.setSeverity(nil, for: event.id) }
            }
        } label: {
            MenuLabel(title: String(localized: "Gravidade"))
        }
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Painel do alerta escolhido: foto, ações com nome, nota e dados.
struct AlertDetail: View {
    let visible: [AlarmEvent]
    let index: Int
    let camera: Camera?
    let actions: AlertActions

    private var event: AlarmEvent { visible[index] }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width - Space.l * 2, 0)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Button { actions.state.viewingPhoto = event.id } label: {
                        AlertPhoto(event: event)
                            .frame(width: width, height: min(width * 9 / 16, proxy.size.height * 0.52).rounded())
                            .clipShape(RoundedRectangle(cornerRadius: Radius.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(event.hasPhoto != true)
                    .help("Ver a foto do alerta ampliada")
                    .accessibilityLabel("Ver a foto do alerta ampliada")
                    navigation
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        AlertSeverityLabel(severity: event.severity).font(.caption)
                        AlertFindings(event: event, detailed: true)
                    }
                    FlowLayout(spacing: Space.s) {
                        AlertActionButtons(event: event, camera: camera, actions: actions)
                    }
                    if let note = event.note {
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text("Nota").font(AppFont.heading)
                            Text(note).textSelection(.enabled)
                        }
                        .padding(Space.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .themedCard(radius: Radius.control)
                    }
                    facts
                }
                .padding(Space.l)
                .frame(width: proxy.size.width, alignment: .leading)
            }
        }
    }

    private var navigation: some View {
        HStack(spacing: Space.s) {
            Text(event.title).font(AppFont.title).lineLimit(2)
            Spacer(minLength: 0)
            Text("\(index + 1) de \(visible.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            step(-1, "chevron.left", String(localized: "Alerta mais novo"))
            step(1, "chevron.right", String(localized: "Alerta mais antigo"))
        }
    }

    private func step(_ delta: Int, _ symbol: String, _ title: String) -> some View {
        Button {
            if let id = AlertRules.step(delta, from: event.id, in: visible) { actions.state.select(id) }
        } label: {
            Image(systemName: symbol)
        }
        .disabled(!visible.indices.contains(index + delta))
        .help(title)
        .accessibilityLabel(title)
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.m, verticalSpacing: Space.xs) {
            fact(String(localized: "Câmera"), cameraText)
            fact(String(localized: "Quando"), AppPreferences.shared.dayFormat.timeText(event.date))
            if let end = event.endDate {
                let seconds = max(Int(end.timeIntervalSince(event.date)), 1)
                fact(String(localized: "Duração"), seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min")
            }
            // O que o equipamento mandou, mesmo quando a IA mudou o título.
            fact(String(localized: "Câmera avisou"),
                 event.kind == .other ? event.event : "\(event.kind.label) (\(event.event))")
            fact(String(localized: "Gravidade"),
                 event.severityOverride == nil ? String(localized: "\(event.severity.label), automática")
                                               : String(localized: "\(event.severity.label), escolhida à mão"))
        }
        .font(AppFont.body)
    }

    private var cameraText: String {
        let name = camera?.displayName ?? event.cameraName
        guard let camera, camera.group != nil || camera.channel > 1 else { return name }
        return "\(name), " + String(localized: "canal \(camera.channel)")
    }

    private func fact(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}

/// A foto lida, com o alerta a que pertence.
private final class LoadedPhoto: ObservableObject {
    @Published var value: (id: AlarmEvent.ID, image: NSImage?)?
}

/// Foto inteira do alerta, no painel e na ampliação: cortar esconderia uma das lentes da câmera dividida.
/// Só aparece a do próprio alerta, nunca a do anterior.
private struct AlertPhoto: View {
    let event: AlarmEvent
    @StateObject private var loaded = LoadedPhoto()

    private struct Request: Hashable {
        let id: AlarmEvent.ID
        let hasPhoto: Bool
    }

    var body: some View {
        (event.hasPhoto == true ? Color.black : Color.primary.opacity(0.06))
            .overlay { content }
            .clipped()
            .task(id: Request(id: event.id, hasPhoto: event.hasPhoto == true)) {
                guard event.hasPhoto == true else {
                    loaded.value = nil
                    return
                }
                let id = event.id
                let image = await AlertImages.shared.full(id)
                if !Task.isCancelled { loaded.value = (id, image) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if event.hasPhoto == true {
            if let value = loaded.value, value.id == event.id {
                if let image = value.image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Text("Foto não encontrada").foregroundStyle(.white.opacity(0.7))
                }
            } else {
                ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
            }
        } else {
            VStack(spacing: Space.s) {
                Image(systemName: event.kind.icon).font(.largeTitle)
                if event.analyzing == true {
                    Text("Analisando a foto…")
                } else {
                    Text("Sem foto para este alerta")
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}

/// Nota de um alerta. O texto fica aqui, para digitar não redesenhar a lista.
struct AlertNoteEditor: View {
    private final class Draft: ObservableObject {
        @Published var text: String
        init(_ text: String) { self.text = text }
    }

    let event: AlarmEvent
    let center: AlarmCenter
    let state: EventsUIState
    @StateObject private var draft: Draft

    init(event: AlarmEvent, center: AlarmCenter, state: EventsUIState) {
        self.event = event
        self.center = center
        self.state = state
        _draft = StateObject(wrappedValue: Draft(event.note ?? ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Nota do alerta").font(AppFont.heading)
            TextEditor(text: $draft.text)
                .font(AppFont.body)
                .scrollContentBackground(.hidden)
                .frame(width: 320, height: 110)
                .background(Theme.control, in: RoundedRectangle(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(Theme.stroke))
            HStack {
                if event.note != nil {
                    Button("Apagar", role: .destructive) { close(saving: "") }
                }
                Spacer()
                Button("Cancelar") { state.editingNote = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Salvar") { close(saving: draft.text) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.l)
    }

    private func close(saving text: String) {
        center.setNote(text, for: event.id)
        state.editingNote = nil
    }
}

/// Foto do alerta em tamanho grande, com as setas do teclado para passar pelos outros alertas da lista.
struct AlarmPhotoViewer: View {
    let events: [AlarmEvent]
    @ObservedObject var state: EventsUIState
    let cameras: [Camera.ID: Camera]
    let actions: AlertActions

    private var index: Int? { events.firstIndex { $0.id == state.viewingPhoto } }

    var body: some View {
        VStack(spacing: 0) {
            if let index {
                let event = events[index]
                let camera = event.cameraID.flatMap { cameras[$0] }
                let name = camera?.displayName ?? event.cameraName
                HStack(spacing: Space.s) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(event.title).font(AppFont.heading)
                        Text("\(name) · \(AppPreferences.shared.dayFormat.timeText(event.date))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(index + 1) de \(events.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }
                        .disabled(index == 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .help("Alerta mais novo")
                        .accessibilityLabel("Alerta mais novo")
                    Button { move(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(index == events.count - 1)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .help("Alerta mais antigo")
                        .accessibilityLabel("Alerta mais antigo")
                }
                .padding(Space.m)
                Divider()
                AlertPhoto(event: event)
                Divider()
                HStack {
                    if let chips = event.analysis?.chips, !chips.isEmpty {
                        Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                        Text(chips.joined(separator: " · ")).font(.caption).lineLimit(1)
                    }
                    Spacer()
                    Button("Salvar foto…") { actions.save(event, cameraName: name) }
                    Button {
                        state.viewingPhoto = nil
                        if let camera { actions.onPlay(camera.id, event.date) }
                    } label: {
                        Label("Ver gravação", systemImage: "play.fill")
                    }
                    .disabled(camera == nil)
                    .help(camera == nil ? AlertActions.missingCamera : String(localized: "Abrir a gravação no momento deste alerta"))
                    Button("Fechar") { state.viewingPhoto = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(Space.m)
            } else {
                // O alerta saiu da lista com a foto aberta.
                Button("Fechar") { state.viewingPhoto = nil }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .frame(minWidth: 720, idealWidth: 960, minHeight: 520, idealHeight: 680)
    }

    /// Passar de foto também muda o alerta escolhido.
    private func move(_ delta: Int) {
        guard let id = AlertRules.step(delta, from: state.viewingPhoto, in: events) else { return }
        state.viewingPhoto = id
        state.select(id)
    }
}

/// Itens lado a lado que passam para a linha de baixo quando falta largura.
struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let origins = arrange(width: bounds.width, subviews: subviews).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (origins: [CGPoint], size: CGSize) {
        // Um item mais largo que a faixa (frase longa) quebra dentro dela.
        AlertRules.flow(subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) },
                        width: width, spacing: spacing)
    }
}
