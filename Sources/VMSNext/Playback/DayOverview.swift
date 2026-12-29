import SwiftUI

/// O dia inteiro em miniatura, embaixo da linha do tempo ampliada: os eventos (sem a contínua), a parte à vista e a
/// agulha. Clicar ou arrastar anda pelo dia.
struct DayOverview: View {
    let day: Date
    let recordings: [Recording]
    /// Em fotos aparecem todas.
    let photos: Bool
    let playhead: PlaybackProgress.Second
    @ObservedObject var zoom: TimelineZoom
    @StateObject private var drag = TimelineHover()

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let thumb = max(CGFloat(zoom.span / TimelineZoom.day) * width, 6)
            let x = CGFloat(zoom.start / max(TimelineZoom.day - zoom.span, 1)) * (width - thumb)
            ZStack(alignment: .leading) {
                Canvas { context, size in draw(context, size: size) }
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.accent.opacity(0.28))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, lineWidth: 1.5))
                    .frame(width: thumb)
                    .offset(x: x.isFinite ? x : 0)
                TimelineNeedle(second: playhead) { date in
                    if Calendar.current.isDate(date, inSameDayAs: day) {
                        Rectangle()
                            .fill(Color.primary)
                            .frame(width: 1.5)
                            .offset(x: CGFloat(seconds(date) / TimelineZoom.day) * width)
                    }
                }
            }
            .background(Theme.background)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.stroke))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let last = drag.dragX ?? value.startLocation.x
                    // Clique fora da parte à vista: leva a janela até lá; arrastar move junto com o mouse.
                    if drag.dragX == nil, value.startLocation.x < x || value.startLocation.x > x + thumb {
                        let fraction = Double(value.location.x / max(width, 1))
                        zoom.pan(by: fraction * TimelineZoom.day - zoom.span / 2 - zoom.start)
                    } else {
                        zoom.pan(by: Double(value.location.x - last) / Double(max(width - thumb, 1)) * (TimelineZoom.day - zoom.span))
                    }
                    drag.dragX = value.location.x
                }
                .onEnded { _ in drag.dragX = nil })
        }
        .frame(height: 14)
        .help(String(localized: "Parte do dia à vista. Arraste para os lados para andar na linha do tempo."))
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Posição da linha do tempo"))
        .accessibilityAdjustableAction { direction in
            zoom.pan(by: direction == .increment ? zoom.span / 2 : -zoom.span / 2)
        }
    }

    private func seconds(_ date: Date) -> TimeInterval {
        date.timeIntervalSince(Calendar.current.startOfDay(for: day))
    }

    private func draw(_ context: GraphicsContext, size: CGSize) {
        for recording in recordings where photos || recording.kind != .regular {
            let start = max(seconds(recording.begin), 0)
            let end = min(seconds(recording.end), TimelineZoom.day)
            guard end >= start else { continue }
            let x = CGFloat(start / TimelineZoom.day) * size.width
            let width = max(CGFloat((end - start) / TimelineZoom.day) * size.width, 2)
            context.fill(Path(CGRect(x: x, y: 4, width: width, height: size.height - 8)),
                         with: .color(recording.kind.color.opacity(0.75)))
        }
    }
}
