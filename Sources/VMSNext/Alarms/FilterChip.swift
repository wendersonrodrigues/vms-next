import SwiftUI

/// Etiqueta com um × para desfazer o que ela mostra.
struct FilterChip: View {
    var icon: String?
    let text: Text
    /// Dica e nome para o VoiceOver do ×.
    let help: String
    let label: String
    let action: () -> Void

    /// Aviso de que só a câmera (ou o NVR) `name` aparece.
    static func only(_ name: String, showAll: @escaping () -> Void) -> FilterChip {
        FilterChip(text: Text("Só \(name)"), help: String(localized: "Mostrar todas as câmeras"),
                   label: String(localized: "Mostrar todas as câmeras"), action: showAll)
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            if let icon { Image(systemName: icon).foregroundStyle(Theme.accent) }
            text.lineLimit(1)
            Button(action: action) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(label)
        }
        .font(.caption)
        .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
        .background(Capsule().fill(Theme.accent.opacity(0.12)))
    }
}
