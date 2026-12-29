import SwiftUI

extension View {
    /// Menu com o desenho dos botões da barra.
    func barMenu() -> some View {
        menuStyle(.button)
            .buttonStyle(.hover)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

/// Item do alto da janela sem o fundo de vidro do macOS 26: o desenho é o do próprio botão.
struct BarItem<Content: View>: ToolbarContent {
    var placement: ToolbarItemPlacement = .primaryAction
    /// Respiro antes do item: o sistema quase encosta um no outro.
    var gap = Space.s
    @ViewBuilder let content: () -> Content

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: placement) { spaced }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { spaced }
        }
    }

    private var spaced: some View { content().padding(.leading, gap) }
}

/// Empurra os itens de cada tela para a direita. O item invisível mantém a altura da barra nas telas sem nenhum:
/// sem ele, ela encolhe e os botões da janela mudam de lugar.
struct SteadyToolbar: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        }
        BarItem {
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }
}

/// Texto de um botão que abre um menu, com a setinha.
struct MenuLabel: View {
    let title: String
    var icon: String?

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon) }
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.6)
        }
    }
}

/// Três grupos, com o do meio no centro da barra. A largura ideal reserva dos dois lados a do lado maior,
/// para o `ViewThatFits` só usar esta forma quando nada vai se sobrepor.
struct CenteredRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        guard sizes.count == 3 else { return .zero }
        let ideal = sizes[1].width + 2 * (max(sizes[0].width, sizes[2].width) + spacing)
        let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal
        return CGSize(width: max(proposed, ideal), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }
}
