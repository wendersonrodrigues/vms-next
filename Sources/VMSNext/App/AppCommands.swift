import SwiftUI

/// Menus do app com atalhos de teclado, como nos apps do Mac: Preferências no ⌘, ; as telas no menu Visualizar
/// (⌘1 a ⌘6); e o menu Mosaico (páginas, voltar ao mosaico e rodízio). Leem o estado da janela em foco.
struct AppCommands: Commands {
    /// Para saber se há câmera.
    @ObservedObject var store: CameraStore
    @FocusedObject private var ui: ContentUIState?
    @ObservedObject private var rotation = RotationStore.shared
    /// Os modelos personalizados novos aparecem no menu na hora.
    @ObservedObject private var layouts = ViewLayoutStore.shared

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Preferências…") { ui?.mode = .preferences }
                .keyboardShortcut(",")
                .disabled(ui == nil)
        }
        CommandGroup(before: .sidebar) {
            screen(.home, "1")
            screen(.live, "2")
            screen(.recordings, "3")
            screen(.events, "4")
            screen(.devices, "5")
            screen(.settings, "6")
            Divider()
            Button("Voltar") { ui?.goBack() }
                .keyboardShortcut("[")
                .disabled(ui?.history.back.isEmpty != false)
            Button("Avançar") { ui?.goForward() }
                .keyboardShortcut("]")
                .disabled(ui?.history.forward.isEmpty != false)
            Button(ui?.listToggleTitle ?? String(localized: "Esconder a lista de câmeras")) { ui?.toggleList() }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(ui?.canToggleList != true)
            Divider()
        }
        CommandMenu("Mosaico") {
            let onMosaic = ui?.mode == .live && ui?.gridSelection == nil
            Button("Página anterior") { ui?.page = max(0, (ui?.page ?? 0) - 1) }
                .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                .disabled(!onMosaic || (ui?.page ?? 0) == 0)
            Button("Próxima página") { if let ui { ui.page = min(ui.pageCount - 1, ui.page + 1) } }
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                .disabled(!onMosaic || (ui?.page ?? 0) >= (ui?.pageCount ?? 1) - 1)
            Button("Voltar ao mosaico") { if let ui, let back = ui.gridSelection { ui.selection = back } }
                .keyboardShortcut(.upArrow, modifiers: [.option, .command])
                .disabled(ui?.mode != .live || ui?.gridSelection == nil)
            // Sem atalho: um F sozinho no menu roubaria a letra da busca.
            Button(ui?.videoFullscreen == true ? String(localized: "Sair da tela cheia") : String(localized: "Vídeo em tela cheia")) {
                ui?.videoFullscreen.toggle()
            }
            .disabled(ui?.mode != .live || store.cameras.isEmpty)
            Divider()
            Picker("Modelo de tela", selection: Binding(get: { ui?.templateID ?? ViewTemplate.autoID },
                                                         set: { ui?.templateID = $0 })) {
                Text("Auto").tag(ViewTemplate.autoID)
                ForEach(layouts.all) { Text($0.title).tag($0.id) }
            }
            .pickerStyle(.menu)
            .disabled(!onMosaic)
            Divider()
            Button(rotation.running ? String(localized: "Parar o rodízio") : String(localized: "Começar o rodízio")) {
                if rotation.steps.isEmpty { ui?.editingRotation = true } else { rotation.toggle() }
            }
            .keyboardShortcut("r", modifiers: [.option, .command])
            .disabled(ui == nil)
            Divider()
            CompactModeMenuItem()
        }
    }

    private func screen(_ mode: ViewMode, _ key: KeyEquivalent) -> some View {
        Button(mode.title) { ui?.mode = mode }
            .keyboardShortcut(key)
            .disabled(ui == nil)
    }
}

/// "Modo coluna" no menu Mosaico (precisa do openWindow do ambiente, como o menu Ajuda).
struct CompactModeMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @ObservedObject private var vault = Vault.shared

    var body: some View {
        Button("Modo coluna") { enterCompactMode(openWindow: openWindow, dismissWindow: dismissWindow) }
            .keyboardShortcut("k", modifiers: [.option, .command])
            .disabled(!vault.isUnlocked)
    }
}
