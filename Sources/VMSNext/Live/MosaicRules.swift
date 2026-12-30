import CoreGraphics
import Foundation

/// Botões que aparecem sobre a imagem de um quadro.
enum TileAction: Hashable { case ptz, sound, photo, record, open }

/// O que Esc faz no Ao vivo.
enum LiveEscape: Equatable { case exitFullscreen, backToGrid }

/// Contas puras do mosaico.
enum MosaicRules {
    /// Colunas e linhas que deixam a imagem 16:9 de cada câmera maior.
    static func autoShape(count: Int, size: CGSize) -> (columns: Int, rows: Int) {
        let total = max(count, 1)
        var best = (columns: 1, rows: total)
        var bestWidth: CGFloat = 0
        for columns in 1 ... total {
            let rows = Int((Double(total) / Double(columns)).rounded(.up))
            let cellWidth = size.width / CGFloat(columns)
            let cellHeight = size.height / CGFloat(rows)
            let videoWidth = min(cellWidth, cellHeight * 16 / 9)
            if videoWidth > bestWidth {
                bestWidth = videoWidth
                best = (columns, rows)
            }
        }
        return best
    }

    /// Com câmeras arrumadas à mão, ou no Auto (`cells` nil), é sempre 1.
    static func pageCount(tiles: Int, cells: Int?, arranged: Bool) -> Int {
        guard let cells, cells > 0, !arranged else { return 1 }
        return max(1, Int((Double(tiles) / Double(cells)).rounded(.up)))
    }

    /// O alto da janela não comporta um botão por modelo: os modelos viram menu.
    /// `width`: largura da área ao lado da lista. `templates`: botões de modelo e os que ficam junto deles (criar, voltar à ordem).
    static func isNarrow(width: CGFloat, templates: Int, pages: Int) -> Bool {
        // Título, modelos abertos, rodízio (só ícone) com os botões fixos e páginas.
        160 + 42 * CGFloat(templates) + 120 + (pages > 1 ? 96 : 0) > width
    }

    /// Botões que cabem num quadro dessa largura, na ordem da tela: PTZ, foto, gravar, abrir e o som no canto,
    /// onde ele continua quando os outros somem.
    /// 90 pt são do nome e cada botão ocupa 28. Abrir e som (quando há) entram sempre.
    static func actions(width: CGFloat, hasPTZ: Bool, hasSound: Bool) -> [TileAction] {
        let room = max(0, Int((width - 90) / 28))
        // Em ordem de prioridade.
        var wanted: [TileAction] = [.open]
        if hasSound { wanted.append(.sound) }
        let essential = wanted.count
        if hasPTZ { wanted.append(.ptz) }
        wanted += [.record, .photo]
        let kept = Set(wanted.prefix(max(room, essential)))
        return [TileAction.ptz, .photo, .record, .open, .sound].filter(kept.contains)
    }

    /// Faixas vazias em volta da imagem num quadro (`size`): o nome e os botões ficam sobre a imagem, não nelas.
    static func margins(size: CGSize, video: CGSize?, part: SplitPart) -> CGSize {
        guard let video, video.width > 0, video.height > 0, size.width > 0, size.height > 0 else { return .zero }
        let height = part == .full ? video.height : video.height / 2
        let scale = min(size.width / video.width, size.height / height)
        let side = (size.width - video.width * scale) / 2
        // Imagem estreita demais para o nome e os botões: usam o quadro todo.
        return CGSize(width: video.width * scale < 200 ? 0 : side, height: (size.height - height * scale) / 2)
    }

    /// O nome do quadro aparece com o mouse nele (ou VoiceOver). Sem imagem fica sempre, para saber qual câmera é.
    static func showsName(pointed: Bool, hasImage: Bool) -> Bool { pointed || !hasImage }

    /// Em tela cheia sai dela; na tela única volta ao mosaico; no mosaico não faz nada (nil).
    static func escape(fullscreen: Bool, single: Bool) -> LiveEscape? {
        if fullscreen { return .exitFullscreen }
        return single ? .backToGrid : nil
    }

    /// Câmera com o PTZ aberto depois do clique no botão dela (nil = fechado). Em tela cheia o painel está
    /// escondido: o botão sempre abre.
    static func openPTZ(current: UUID?, tapped: UUID, fullscreen: Bool) -> UUID? {
        !fullscreen && current == tapped ? nil : tapped
    }
}
