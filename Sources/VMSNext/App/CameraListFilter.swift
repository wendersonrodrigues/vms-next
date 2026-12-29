import Foundation

/// Busca da lista de câmeras, sem tela. Ignora acentos, maiúsculas e espaços nas pontas.
enum CameraListFilter {
    /// Com busca preenchida, a lista é filtrada e não reordena.
    static func isActive(_ query: String) -> Bool { !folded(query).isEmpty }

    /// Item que combina aparece com tudo dentro; senão, só com o que combina lá dentro.
    static func nodes(_ nodes: [SidebarNode], matching query: String) -> [SidebarNode] {
        guard isActive(query) else { return nodes }
        let wanted = folded(query)
        return nodes.compactMap { node in
            if folded(node.title).contains(wanted) { return node }
            let children = self.nodes(node.children ?? [], matching: query)
            guard !children.isEmpty else { return nil }
            var node = node
            node.children = children
            return node
        }
    }

    private static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}
