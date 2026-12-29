import CoreGraphics

/// Onde ficam as duas lentes de uma câmera dividida: lado a lado, empilhadas ou uma no canto da outra.
enum LensLayout: String, CaseIterable {
    case side, stacked, corner

    static let gap: CGFloat = 2
    /// Lente pequena do canto: largura e distância da borda.
    static let cornerWidth: CGFloat = 250
    static let cornerMargin: CGFloat = 12

    /// Retângulo de cada lente numa área (origem no alto), já na proporção da lente: metade de um vídeo com as
    /// duas imagens uma em cima da outra. `parts` vem na ordem da câmera; `swapped` troca as duas. Uma lente só
    /// ocupa a área toda.
    func frames(parts: [SplitPart], swapped: Bool, video: CGSize, in size: CGSize) -> [SplitPart: CGRect] {
        // Sem o tamanho do vídeo ainda, lentes 16:9.
        let aspect = video.width > 0 && video.height > 0 ? video.width / (video.height / 2) : 16 / 9
        /// Maior lente que cabe em `box`, centralizada nele.
        func fit(_ box: CGRect) -> CGRect {
            let width = max(min(box.width, box.height * aspect), 0)
            let height = width / aspect
            return CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
        }
        let area = CGRect(origin: .zero, size: size)
        let order = swapped ? Array(parts.reversed()) : parts
        guard order.count == 2 else {
            return Dictionary(order.map { ($0, fit(area)) }, uniquingKeysWith: { first, _ in first })
        }
        let first: CGRect, second: CGRect
        switch self {
        case .side:
            let lens = fit(CGRect(x: 0, y: 0, width: (size.width - Self.gap) / 2, height: size.height))
            // As duas juntas no meio, sem espaço sobrando entre elas.
            let x = (size.width - lens.width * 2 - Self.gap) / 2
            first = CGRect(x: x, y: area.midY - lens.height / 2, width: lens.width, height: lens.height)
            second = first.offsetBy(dx: lens.width + Self.gap, dy: 0)
        case .stacked:
            let lens = fit(CGRect(x: 0, y: 0, width: size.width, height: (size.height - Self.gap) / 2))
            let y = (size.height - lens.height * 2 - Self.gap) / 2
            first = CGRect(x: area.midX - lens.width / 2, y: y, width: lens.width, height: lens.height)
            second = first.offsetBy(dx: 0, dy: lens.height + Self.gap)
        case .corner:
            first = fit(area)
            // Em área pequena a lente do canto encolhe, para não tomar a grande.
            let width = max(min(Self.cornerWidth, size.width / 4, size.height * 0.3 * aspect), 0)
            let height = width / aspect
            second = CGRect(x: size.width - width - Self.cornerMargin, y: size.height - height - Self.cornerMargin,
                            width: width, height: height)
        }
        return [order[0]: first, order[1]: second]
    }
}
