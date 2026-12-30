import SwiftUI

extension View {
    /// Formulário de uma tela inteira (Configurações e Preferências): acompanha a largura da janela. O agrupado do
    /// macOS para nos 724 pt e fica no meio; nas janelinhas ele continua servindo.
    @ViewBuilder
    func pageForm() -> some View {
        if #available(macOS 15, *) {
            formStyle(PageFormStyle())
        } else {
            formStyle(.grouped)
        }
    }

    /// Título e rodapé de uma tela: a mesma coluna do formulário, no meio de uma janela enorme.
    func pageColumn() -> some View {
        frame(maxWidth: SettingsLayout.content).frame(maxWidth: .infinity)
    }
}

/// O desenho do formulário agrupado: título, caixa com uma linha por ajuste e texto de apoio.
@available(macOS 15, *)
private struct PageFormStyle: FormStyle {
    /// Com a margem da linha (10), dá os `CompactLayout.formMargins` que as peças contam.
    private static let row: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                Group(sections: configuration.content) { sections in
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: Space.s) {
                            if !section.header.isEmpty {
                                VStack(alignment: .leading, spacing: Space.xxs) { section.header }
                                    .font(AppFont.heading)
                                    .padding(.horizontal, Self.row)
                            }
                            if !section.content.isEmpty { box(section.content) }
                            if !section.footer.isEmpty {
                                VStack(alignment: .leading, spacing: Space.xxs) { section.footer }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, Self.row)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .labeledContentStyle(PageLabeledContentStyle())
            .padding(Space.xl)
            .pageColumn()
        }
    }

    private func box(_ rows: SubviewsCollection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                row
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.row)
                    .padding(.vertical, Space.s)
                if row.id != rows.last?.id {
                    Rectangle().fill(Theme.stroke).frame(height: 1).padding(.horizontal, Self.row)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Theme.stroke))
    }
}

/// Nome à esquerda e valor à direita, como no formulário do sistema.
private struct PageLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.s) {
            configuration.label.frame(maxWidth: .infinity, alignment: .leading)
            configuration.content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// Escolha com todas as opções à vista: o nome em cima e uma opção por linha.
struct OptionList<Value: Hashable, Options: View>: View {
    let title: String
    var detail: String?
    @Binding var selection: Value
    @ViewBuilder let options: Options

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            FieldLabel(title, detail: detail)
            Picker(title, selection: $selection) { options }
                .labelsHidden()
                .pickerStyle(.radioGroup)
        }
        // Na janela larga, a marca de cada opção continua perto do nome dela.
        .frame(maxWidth: 420, alignment: .leading)
    }
}
