import SwiftUI

/// Janelinha do ajuste de imagem: quatro controles e Resetar.
struct ImageAdjustmentPanel: View {
    @ObservedObject var store: ImageAdjustmentStore

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Ajuste de imagem").font(AppFont.heading)
            Grid(alignment: .leading, horizontalSpacing: Space.s, verticalSpacing: Space.s) {
                row("Brilho", \.brightness)
                row("Contraste", \.contrast)
                row("Nitidez", \.sharpness, range: 0...100)
                row("Saturação", \.saturation)
            }
            Text("Só na tela: o vídeo não muda.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Resetar") { store.reset() }
                    .disabled(store.value.isNeutral)
            }
        }
        .padding(Space.m)
        .frame(width: 300)
    }

    private func row(_ title: LocalizedStringKey, _ key: WritableKeyPath<ImageAdjustment, Int>,
                     range: ClosedRange<Double> = -100...100) -> some View {
        let value = store.value[keyPath: key]
        let text = value > 0 ? "+\(value)" : "\(value)"
        // Sem `step`: no macOS ele desenha marcas na barra. Arredonda e só grava quando o inteiro muda.
        let binding = Binding(get: { Double(store.value[keyPath: key]) }, set: {
            let new = Int($0.rounded())
            if new != store.value[keyPath: key] { store.value[keyPath: key] = new }
        })
        return GridRow {
            Text(title).accessibilityHidden(true)
            Slider(value: binding, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(text)
            Text(verbatim: text)
                .monospacedDigit()
                .frame(width: 40, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}
