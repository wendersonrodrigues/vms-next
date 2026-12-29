import SwiftUI

/// Menu do botão direito sobre a imagem ao vivo (quadro do mosaico e tela única).
struct LiveCameraMenu: View {
    let camera: Camera
    let recording: Bool
    let onEdit: () -> Void
    var onSettings: (() -> Void)?
    let onReconnect: () -> Void
    let onRecord: () -> Void
    let onPhoto: () -> Void
    var onPTZ: (() -> Void)?
    /// Itens a mais, num grupo próprio.
    var extra: AnyView?
    var onRename: (() -> Void)?
    var onToggleSplit: (() -> Void)?

    var body: some View {
        Button("Editar câmera…", action: onEdit)
        if let onSettings { Button("Configurações…", action: onSettings) }
        Button("Reconectar", action: onReconnect)
        Button(recording ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac"), action: onRecord)
        Button("Salvar foto", action: onPhoto)
        if let onPTZ { Button("PTZ", action: onPTZ) }
        if let extra {
            Divider()
            extra
        }
        if onToggleSplit != nil || onRename != nil { Divider() }
        if let onRename { Button("Renomear este quadro…", action: onRename) }
        if let onToggleSplit {
            Button(camera.split == nil ? String(localized: "Dividir em duas (split virtual)") : String(localized: "Desfazer divisão"), action: onToggleSplit)
        }
    }
}

extension View {
    /// A imagem para o VoiceOver: nome, estado e as ações do menu do botão direito.
    func liveImageAccessibility(label: String, value: String, recording: Bool, openTitle: String,
                                onOpen: (() -> Void)?, onRecord: @escaping () -> Void,
                                onReconnect: @escaping () -> Void, onEdit: @escaping () -> Void,
                                onPhoto: (() -> Void)? = nil, onPTZ: (() -> Void)? = nil) -> some View {
        accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAddTraits(.isImage)
            .accessibilityAction(named: openTitle) { onOpen?() }
            .accessibilityAction(named: recording ? String(localized: "Parar gravação no Mac") : String(localized: "Gravar no Mac"),
                                 onRecord)
            .accessibilityAction(named: "Reconectar", onReconnect)
            .accessibilityAction(named: "Editar câmera", onEdit)
            .accessibilityActions {
                if let onPhoto { Button("Salvar foto", action: onPhoto) }
                if let onPTZ { Button("PTZ", action: onPTZ) }
            }
    }
}
