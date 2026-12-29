import Foundation

/// Guarda os valores lidos (ou já gravados) de uma tela, para saber se algo mudou. Vazio = nada
/// carregado = sem mudança.
struct ChangeTracker {
    private var saved: [String: AnyHashable] = [:]

    /// Troca só as chaves recebidas.
    mutating func mark(_ values: [String: AnyHashable]) {
        saved.merge(values) { _, new in new }
    }

    mutating func clear() {
        saved = [:]
    }

    /// Chave que não foi marcada também é mudança, desde que algo já tenha sido marcado.
    func differs(_ values: [String: AnyHashable]) -> Bool {
        !saved.isEmpty && values.contains { key, value in saved[key] != value }
    }
}

/// Confirmação pedida antes de gravar.
struct SavePrompt {
    let title: String
    let message: String
    let button: String
    var destructive = false
}

/// O que uma tela de configuração diz sobre si, para o rodapé comum cuidar de Salvar.
@MainActor protocol SettingsDraft: ObservableObject {
    var camera: Camera { get }
    /// Lendo ou gravando.
    var busy: Bool { get }
    var error: String? { get }
    var notice: String? { get }
    var hasChanges: Bool { get }
    var canSave: Bool { get }
    /// Valor inválido (ou outro motivo mostrado no rodapé) que impede salvar.
    var blockReason: String? { get }
    var savePrompt: SavePrompt? { get }
    /// O que o Salvar faz quando fica aceso sem mudança nenhuma.
    var saveHint: String? { get }
    /// Nomes de todas as configurações que a tela pode gravar (para saber quando duas telas se pisam).
    var configNames: Set<String> { get }
    /// Canal da tela no aviso; 0 = todos os canais.
    var settingsChannel: Int { get }
    /// Recado da última gravação que não pode se perder (reiniciar, endereço novo): o aviso o mostra no
    /// lugar de "Configurações salvas" e o mantém o minuto inteiro.
    var importantNotice: String? { get }
    var diagnosticText: String? { get set }
    func load() async
    /// Grava, já confirmado.
    func save() async
    func diagnostic() async -> String
}

extension SettingsDraft {
    var canSave: Bool { hasChanges }
    var blockReason: String? { nil }
    var savePrompt: SavePrompt? { nil }
    var saveHint: String? { nil }
    var settingsChannel: Int { camera.channel }
    var importantNotice: String? { nil }
}
