import SwiftUI

/// Rótulo de configuração: só o nome à vista. A explicação aparece ao passar o mouse no ⓘ.
struct FieldLabel: View {
    let title: String
    var detail: String?
    /// Risco ou situação que a pessoa precisa ver antes de mexer: fica escrito embaixo, fora do ⓘ.
    var pinned = false

    /// `original` é o nome do ajuste no equipamento: não aparece na tela.
    init(_ title: String, original _: String? = nil, detail: String? = nil, pinned: Bool = false) {
        self.title = title
        self.detail = detail?.isEmpty == true ? nil : detail
        self.pinned = pinned
    }

    var body: some View {
        if let detail, !pinned {
            HStack(spacing: Space.xs) {
                Text(title)
                InfoTip(text: detail)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityHint(detail)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Título de uma seção, com a explicação no ⓘ em vez de um texto fixo embaixo.
struct SectionTitle: View {
    private let title: Text
    private let info: String?

    /// `original` é o nome da seção no equipamento: não aparece na tela.
    init(_ title: LocalizedStringKey, original _: String? = nil, info: String?) {
        self.title = Text(title)
        self.info = info
    }

    /// Título já traduzido, com o nome no equipamento no fim, entre parênteses: "E-mail de alarme (Email)". Só o título aparece.
    init(combined: String, info: String?) {
        title = Text(verbatim: Self.split(combined).name)
        self.info = info
    }

    /// O nome no equipamento só vem se for diferente do atual.
    static func split(_ combined: String) -> (name: String, original: String?) {
        guard combined.hasSuffix(")"), let open = combined.range(of: " (", options: .backwards) else { return (combined, nil) }
        let name = String(combined[..<open.lowerBound])
        let original = String(combined[open.upperBound...].dropLast())
        return (name, original == name ? nil : original)
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            title
            if let info {
                InfoTip(text: info)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(info ?? "")
        .accessibilityAddTraits(.isHeader)
    }
}

/// ⓘ ao lado de um ajuste: a explicação aparece ao parar o mouse em cima ou ao clicar.
struct InfoTip: View {
    let text: String

    @StateObject private var hover = HoverFlag()
    @StateObject private var shown = HoverFlag()

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 12))
            .foregroundStyle(hover.on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
            .frame(width: 20, height: 18)
            .contentShape(Rectangle())
            .onHover { hover.on = $0 }
            .onTapGesture { shown.on = true }
            // A pequena espera evita uma fila de balões ao atravessar a tela com o mouse.
            .task(id: hover.on) {
                try? await Task.sleep(for: .milliseconds(hover.on ? 250 : 100))
                if !Task.isCancelled, shown.on != hover.on { shown.on = hover.on }
            }
            .popover(isPresented: $shown.on, arrowEdge: .top) {
                Text(text)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.m)
            }
            .accessibilityHidden(true)
    }
}

/// Grupos da coluna de categorias das Configurações.
enum SettingsGroup: String, CaseIterable {
    /// NVR: as câmeras de cada canal, o modo e o estado dos canais (vem antes, é o que mais se usa no NVR).
    case channels = "Câmeras e canais"
    case image = "Imagem"
    case storage = "Gravação e armazenamento"
    case alarms = "Alarmes"
    case device = "Equipamento"
}

/// Rodapé das telas de configuração que gravam no equipamento: aviso ou motivo do bloqueio à esquerda e
/// Diagnóstico…, Recarregar e Salvar à direita, sempre nessa ordem (Salvar é a ação principal, com Return).
/// Também cuida da confirmação antes de gravar e da folha do diagnóstico.
struct SettingsFooter<Model: SettingsDraft>: View {
    @ObservedObject private var model: Model
    @StateObject private var state = FooterState()
    @EnvironmentObject private var unsaved: UnsavedChanges
    @Environment(\.settingsCategory) private var category
    @Environment(\.settingsName) private var name
    @Environment(\.settingsSearching) private var searching

    init(_ model: Model) {
        self.model = model
    }

    var body: some View {
        HStack {
            if state.otherScreenChanged {
                Label("Esta configuração mudou em outra tela. Recarregue antes de salvar.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let reason = model.blockReason {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice = model.notice {
                Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let hint = model.saveHint {
                Text(hint).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if model.hasChanges {
                Text("Há alterações não salvas").font(.callout).foregroundStyle(.secondary)
            }
            Button("Diagnóstico…") { Task { model.diagnosticText = await model.diagnostic() } }
                .disabled(model.busy)
            Button("Recarregar") {
                state.otherScreenChanged = false
                Task { await model.load() }
            }
                .keyboardShortcut("r")
                .disabled(model.busy)
            Button("Salvar") {
                if let prompt = model.savePrompt {
                    state.prompt = prompt
                } else {
                    save()
                }
            }
            // Com o foco na busca, Return não pode gravar nada no equipamento.
            .keyboardShortcut(searching ? nil : .defaultAction)
            .buttonStyle(.appProminent)
            .disabled(!model.canSave || model.busy || model.blockReason != nil || state.otherScreenChanged)
        }
        .padding(Space.m)
        .confirmationDialog(state.prompt?.title ?? "", isPresented: Binding(
            get: { state.prompt != nil }, set: { if !$0 { state.prompt = nil } }
        ), presenting: state.prompt) { prompt in
            Button(prompt.button, role: prompt.destructive ? .destructive : nil) { save() }
            Button("Cancelar", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .sheet(isPresented: Binding(get: { model.diagnosticText != nil }, set: { if !$0 { model.diagnosticText = nil } })) {
            DiagnosticSheet(text: model.diagnosticText ?? "").sheetControls()
        }
        .onAppear(perform: appeared)
        .onDisappear(perform: left)
        .onReceive(unsaved.$written) { react(to: $0) }
        // Uma leitura que terminou (por qualquer caminho) destrava o Salvar.
        .onChange(of: model.busy) { _, busy in
            if !busy, !model.hasChanges { state.otherScreenChanged = false }
        }
    }

    private func appeared() {
        state.since = unsaved.written?.id ?? 0
        if let category, let name {
            state.screen = (SettingsKey(model, category: category), String(localized: "\(category.title) de \(name)"))
        }
    }

    private func left() {
        guard let screen = state.screen else { return }
        let unsaved = unsaved, model = model, stale = state.otherScreenChanged
        Task { await unsaved.left(model, key: screen.key, title: screen.title, stale: stale) }
    }

    /// Continua mesmo que a tela suma no meio.
    private func save() {
        guard !state.otherScreenChanged else { return }
        let unsaved = unsaved, model = model, key = state.screen?.key
        Task {
            await model.save()
            if model.error == nil, let key { unsaved.saved(key, configs: model.configNames, by: model) }
        }
    }

    /// Outra gravação no mesmo equipamento: sem mudança aqui, relê; com mudança, trava o Salvar.
    private func react(to written: UnsavedChanges.Written?) {
        guard let written, let since = state.since, written.id > since else { return }
        state.since = written.id
        guard written.source != ObjectIdentifier(model) else { return }
        let model = model, state = state
        Task {
            while model.busy { try? await Task.sleep(for: .milliseconds(100)) }
            guard written.affects(endpoint: DeviceMonitor.endpoint(of: model.camera), configs: model.configNames) else { return }
            if model.hasChanges {
                state.otherScreenChanged = true
            } else {
                await model.load()
            }
        }
    }
}

private final class FooterState: ObservableObject {
    /// A confirmação aberta (guardada no clique, com o título da hora).
    @Published var prompt: SavePrompt?
    /// Outra tela gravou a mesma configuração e aqui há mudança.
    @Published var otherScreenChanged = false
    /// Gravações anteriores à tela aparecer não contam.
    var since: Int?
    var screen: (key: SettingsKey, title: String)?
}
