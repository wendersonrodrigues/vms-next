import SwiftUI

/// Avisos de conexão e de senha sobre a imagem ao vivo (quadro do mosaico e tela única).
struct LiveStatusOverlay: View {
    let status: LiveStream.Status
    /// Margem da mensagem de erro (menor nos quadros).
    var padding: CGFloat = Space.l
    let onEdit: () -> Void

    var body: some View {
        switch status {
        case .idle, .playing:
            EmptyView()
        case .connecting:
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Conectando…").lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .modifier(StatusBox())
        case .needsPassword:
            VStack(spacing: 8) {
                Image(systemName: "key.fill").font(.title2)
                Text("Senha não definida").lineLimit(2).minimumScaleFactor(0.7)
                Button("Definir senha", action: onEdit)
            }
            .font(.caption)
            .modifier(StatusBox())
        case let .failed(message, retrying):
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.warning)
                Text(message).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7)
                if retrying {
                    Text("Tentando novamente…").lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
                } else {
                    Button("Corrigir senha", action: onEdit)
                }
            }
            .font(.caption)
            .modifier(StatusBox())
            .padding(padding)
        }
    }

    /// Estado da imagem, como o VoiceOver o lê.
    static func spoken(_ status: LiveStream.Status, recording: Bool) -> String {
        let suffix = recording ? String(localized: ", gravando no Mac") : ""
        switch status {
        case .idle, .playing: return String(localized: "Ao vivo") + suffix
        case .connecting: return String(localized: "Conectando") + suffix
        case .needsPassword: return String(localized: "Senha não definida")
        case let .failed(message, _): return String(localized: "Sem conexão: \(message)") + suffix
        }
    }
}

/// Fundo do aviso, da cor do quadro: some no quadro vazio e deixa ler por cima da última imagem.
private struct StatusBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Space.s)
            .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: Radius.small))
    }
}
