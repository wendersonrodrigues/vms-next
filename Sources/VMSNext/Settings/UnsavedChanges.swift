import SwiftUI

/// Tela de configuração de um equipamento: quem o aviso representa.
struct SettingsKey: Hashable {
    let endpoint: String
    let channel: Int
    let category: SettingsCategory
}

extension SettingsKey {
    @MainActor init(_ draft: any SettingsDraft, category: SettingsCategory) {
        self.init(endpoint: DeviceMonitor.endpoint(of: draft.camera), channel: draft.settingsChannel, category: category)
    }
}

/// Aviso ao sair de uma tela com mudança não salva. Guarda o modelo da tela, que ainda consegue salvar
/// ("Salvar agora"). Como o Salvar regrava a configuração inteira a partir da última leitura, um rascunho
/// fica travado quando outra tela do mesmo equipamento grava uma configuração em comum.
@MainActor final class UnsavedChanges: ObservableObject {
    enum Phase: Equatable { case waiting, saving, saved(String), failed(String), blocked(String) }

    struct Pending {
        /// Ordem da saída: diz qual aviso é o mais novo.
        let id: Int
        let key: SettingsKey
        let title: String
        let draft: any SettingsDraft
    }

    /// Última gravação que deu certo, para a tela aberta reler ou travar.
    struct Written: Equatable {
        let id: Int
        let key: SettingsKey
        let configs: Set<String>
        /// O modelo que gravou (ele não precisa reagir à própria gravação).
        let source: ObjectIdentifier?

        var endpoint: String { key.endpoint }

        func affects(endpoint: String, configs: Set<String>) -> Bool {
            self.endpoint == endpoint && !self.configs.isDisjoint(with: configs)
        }
    }

    static let otherScreen = String(localized: "Outra tela deste equipamento mudou a mesma configuração. Abra a tela de novo para ajustar.")
    static let cannotSave = String(localized: "Não dá para salvar esta mudança por aqui. Abra a tela de novo.")
    static let savedText = String(localized: "Configurações salvas")

    @Published private(set) var pending: Pending?
    @Published private(set) var phase = Phase.waiting
    @Published private(set) var written: Written?

    private let duration: Duration
    private let savedDuration: Duration
    private var leaves = 0
    private var writes = 0
    /// Outra tela gravou enquanto o "Salvar agora" rodava: se ele falhar, não dá para tentar de novo.
    private var overtaken = false
    /// Confirmação aberta: o relógio para.
    private var held = false
    private var clock: Task<Void, Never>?
    /// Quando o aviso sai sozinho; nil com o relógio parado.
    private(set) var deadline: ContinuousClock.Instant?
    /// Gravações feitas fora do rodapé (configs nil = qualquer uma).
    private var outside: [(endpoint: String, configs: Set<String>?)] = []

    init(duration: Duration = .seconds(60), savedDuration: Duration = .seconds(4)) {
        self.duration = duration
        self.savedDuration = savedDuration
    }

    var message: String? {
        guard let pending else { return nil }
        let notSaved = String(localized: "as mudanças não foram salvas")
        switch phase {
        case .waiting: return "\(pending.title): \(notSaved)"
        case .saving: return "\(pending.title): " + String(localized: "Salvando…")
        case let .saved(text): return "\(pending.title): \(text)"
        case let .failed(reason), let .blocked(reason): return "\(pending.title): \(notSaved). \(reason)"
        }
    }

    /// A tela sumiu. `stale`: outra tela já tinha gravado a mesma configuração enquanto ela estava aberta.
    func left(_ draft: any SettingsDraft, key: SettingsKey, title: String, stale: Bool = false) async {
        leaves += 1
        let id = leaves
        let writesBefore = writes
        let outsideBefore = outside.count
        var waited = false
        while draft.busy {
            waited = true
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Uma saída mais nova já pôs o aviso dela.
        guard id > (pending?.id ?? 0) else { return }
        let newer = written.flatMap { $0.id > writesBefore && $0.source != ObjectIdentifier(draft) ? $0 : nil }
        if newer?.key == key { return }
        let changedOutside = outside.dropFirst(outsideBefore).contains {
            $0.endpoint == key.endpoint && ($0.configs.map { !$0.isDisjoint(with: draft.configNames) } ?? true)
        }

        let phase: Phase
        if !draft.hasChanges {
            // Gravou depois de a tela sumir: o recado importante não pode sumir calado.
            guard waited, draft.error == nil, let important = draft.importantNotice else { return }
            phase = .saved(important)
        } else if stale || changedOutside || newer?.affects(endpoint: key.endpoint, configs: draft.configNames) == true {
            phase = .blocked(Self.otherScreen)
        } else if let reason = blocking(draft) {
            phase = .blocked(reason)
        } else if waited, let error = draft.error {
            phase = .failed(error)
        } else {
            phase = .waiting
        }
        overtaken = false
        self.phase = phase
        pending = Pending(id: id, key: key, title: title, draft: draft)
        restartClock()
    }

    /// Uma tela gravou. A mesma tela tira o aviso; configuração em comum no mesmo equipamento trava.
    func saved(_ key: SettingsKey, configs: Set<String>, by source: AnyObject? = nil) {
        publish(key, configs: configs, source: source)
        if pending?.key == key {
            dismiss()
        } else {
            overtake(endpoint: key.endpoint, configs: configs)
        }
    }

    /// Algo fora do rodapé pediu uma gravação ao equipamento (deu certo ou não): um rascunho guardado que
    /// tenha configuração em comum ficou velho, mesmo que seja da mesma tela. `configs` nil = qualquer uma.
    func changed(endpoint: String, configs: Set<String>?) {
        outside.append((endpoint, configs))
        overtake(endpoint: endpoint, configs: configs)
    }

    /// Grava o rascunho guardado (já confirmado, se a tela pede confirmação).
    func saveNow() async {
        guard let current = pending, !current.draft.busy else { return }
        switch phase {
        case .waiting, .failed: break
        case .saving, .saved, .blocked: return
        }
        if let reason = blocking(current.draft) {
            phase = .blocked(reason)
            restartClock()
            return
        }
        overtaken = false
        phase = .saving
        stopClock()

        await current.draft.save()

        let error = current.draft.error
        if error == nil { publish(current.key, configs: current.draft.configNames, source: current.draft) }
        // O resultado de um aviso antigo não mexe no novo (a não ser que ele tenha ficado velho).
        guard pending?.id == current.id else {
            if error == nil, pending?.key != current.key {
                overtake(endpoint: current.key.endpoint, configs: current.draft.configNames)
            }
            return
        }
        if let error {
            phase = overtaken ? .blocked(Self.otherScreen) : .failed(error)
        } else {
            phase = .saved(current.draft.importantNotice ?? Self.savedText)
        }
        restartClock()
    }

    func dismiss() {
        stopClock()
        pending = nil
        phase = .waiting
        held = false
    }

    func hold() {
        held = true
        stopClock()
    }

    func release() {
        held = false
        restartClock()
    }

    private func blocking(_ draft: any SettingsDraft) -> String? {
        draft.blockReason ?? (draft.canSave ? nil : Self.cannotSave)
    }

    private func publish(_ key: SettingsKey, configs: Set<String>, source: AnyObject?) {
        writes += 1
        written = Written(id: writes, key: key, configs: configs, source: source.map(ObjectIdentifier.init))
    }

    private func overtake(endpoint: String, configs: Set<String>?) {
        guard let pending, pending.key.endpoint == endpoint,
              configs.map({ !pending.draft.configNames.isDisjoint(with: $0) }) ?? true else { return }
        switch phase {
        case .waiting, .failed: phase = .blocked(Self.otherScreen)
        case .saving: overtaken = true
        case .saved, .blocked: break
        }
    }

    private func stopClock() {
        clock?.cancel()
        deadline = nil
    }

    /// Recomeça a contagem (parada enquanto grava ou confirma).
    private func restartClock() {
        stopClock()
        guard pending != nil, !held, phase != .saving else { return }
        let end = ContinuousClock.now + (phase == .saved(Self.savedText) ? savedDuration : duration)
        deadline = end
        clock = Task { [weak self] in
            try? await Task.sleep(until: end, clock: .continuous)
            if !Task.isCancelled { self?.dismiss() }
        }
    }
}

// MARK: - Na tela

private struct SettingsCategoryKey: EnvironmentKey { static let defaultValue: SettingsCategory? = nil }
private struct SettingsNameKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// Categoria de configuração aberta (o rodapé a usa no aviso).
    var settingsCategory: SettingsCategory? {
        get { self[SettingsCategoryKey.self] }
        set { self[SettingsCategoryKey.self] = newValue }
    }

    /// Nome do equipamento ou canal aberto. No NVR não dá para tirar do `camera` do modelo.
    var settingsName: String? {
        get { self[SettingsNameKey.self] }
        set { self[SettingsNameKey.self] = newValue }
    }
}

/// O aviso embaixo da área principal. Sempre presente (só o conteúdo muda), para não recriar a tela.
struct UnsavedNotice: ViewModifier {
    @ObservedObject var unsaved: UnsavedChanges
    /// Vídeo em tela cheia.
    let hidden: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var confirmation = BannerConfirmation()

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // A animação fica só no aviso: o que está em cima (vídeo) não é animado.
                VStack(spacing: 0) {
                    if !hidden, let pending = unsaved.pending {
                        banner(pending)
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: unsaved.pending?.id)
            }
            // Sem isto, a altura mínima dos textos (medidos na menor largura) passa da janela e corta o topo e o pé.
            .frame(minHeight: 0, maxHeight: .infinity)
            .onChange(of: unsaved.message) { _, message in
                if !hidden, let message { AccessibilityNotification.Announcement(message).post() }
            }
            .onChange(of: unsaved.pending?.id) { confirmation.request = nil }
            .onChange(of: confirmation.request != nil) { _, open in
                if open { unsaved.hold() } else { unsaved.release() }
            }
            .confirmationDialog(confirmation.request?.prompt.title ?? "", isPresented: Binding(
                get: { confirmation.request != nil }, set: { if !$0 { confirmation.request = nil } }
            ), presenting: confirmation.request) { request in
                Button(request.prompt.button, role: request.prompt.destructive ? .destructive : nil) {
                    if unsaved.pending?.id == request.id { Task { await unsaved.saveNow() } }
                }
                Button("Cancelar", role: .cancel) {}
            } message: { request in
                Text(request.prompt.message)
            }
    }

    private func banner(_ pending: UnsavedChanges.Pending) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Space.m) {
                HStack(spacing: Space.s) {
                    icon
                    Text(unsaved.message ?? "")
                        .font(AppFont.body)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if let title = buttonTitle {
                    Button(title) {
                        if let prompt = pending.draft.savePrompt {
                            confirmation.request = .init(id: pending.id, prompt: prompt)
                        } else {
                            Task { await unsaved.saveNow() }
                        }
                    }
                    .fixedSize()
                }
                Button { unsaved.dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Fechar aviso")
                    .accessibilityLabel("Fechar aviso")
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
        }
        .background(Theme.surfaceHigh)
    }

    private var buttonTitle: String? {
        switch unsaved.phase {
        case .waiting: return String(localized: "Salvar agora")
        case .failed: return String(localized: "Tentar de novo")
        case .saving, .saved, .blocked: return nil
        }
    }

    @ViewBuilder private var icon: some View {
        switch unsaved.phase {
        case .saving:
            ProgressView().controlSize(.small)
        case .saved:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
        case .waiting, .failed, .blocked:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
        }
    }
}

/// A confirmação aberta pelo aviso, presa ao aviso que a pediu.
private final class BannerConfirmation: ObservableObject {
    struct Request { let id: Int; let prompt: SavePrompt }
    @Published var request: Request?
}
