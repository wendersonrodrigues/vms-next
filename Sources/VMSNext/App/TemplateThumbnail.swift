import SwiftUI

/// Miniatura chapada de um modelo de tela, desenhada a partir dos próprios quadros do modelo (vale também
/// para os modelos personalizados). O fundo do escolhido é de quem a usa.
struct TemplateThumbnail: View {
    /// nil = Auto.
    let template: ViewTemplate?
    var selected = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                if let template {
                    let gap: CGFloat = 1.5
                    let cw = (size.width - gap * CGFloat(template.columns - 1)) / CGFloat(template.columns)
                    let ch = (size.height - gap * CGFloat(template.rows - 1)) / CGFloat(template.rows)
                    ForEach(template.cells.indices, id: \.self) { index in
                        let cell = template.cells[index]
                        cellShape
                            .frame(width: cw * CGFloat(cell.w) + gap * CGFloat(cell.w - 1),
                                   height: ch * CGFloat(cell.h) + gap * CGFloat(cell.h - 1))
                            .offset(x: CGFloat(cell.x) * (cw + gap), y: CGFloat(cell.y) * (ch + gap))
                    }
                } else {
                    cellShape
                    // Letras vazadas: aparecem sobre qualquer fundo, nos dois temas.
                    Text("AUTO")
                        .font(.system(size: 7, weight: .heavy))
                        .fixedSize()
                        .frame(width: size.width, height: size.height)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
        }
        .frame(width: 24, height: 16)
    }

    private var cellShape: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(selected ? Theme.onSelection : Color.primary.opacity(0.55))
    }
}
