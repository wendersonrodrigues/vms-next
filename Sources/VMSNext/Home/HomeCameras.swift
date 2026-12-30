import SwiftUI

/// "Câmeras agora": um quadro por câmera (dois na dividida, como na lista), com a última imagem dela. Só esta parte observa as miniaturas.
struct HomeCameras: View {
    let onOpenLive: (SidebarItem) -> Void

    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var thumbnails = HomeThumbnails.shared
    @ObservedObject private var recorder = LocalRecorder.shared

    var body: some View {
        HomeSection(title: "Câmeras agora") {
            Text(HomeRules.counts(cameras: store.standaloneCameras.count, recorders: store.groups.count))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Abrir o mosaico") {
                // Sem câmera avulsa, o mosaico do primeiro NVR.
                if store.standaloneCameras.isEmpty, let group = store.groups.first {
                    onOpenLive(.group(group))
                } else {
                    onOpenLive(.all)
                }
            }
            .controlSize(.small)
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: Space.m)], spacing: Space.m) {
                ForEach(HomeRules.tiles(ThumbnailQueue.cameras(from: store.cameras)), id: \.self) { tile in
                    let camera = tile.camera
                    HomeCameraTile(camera: camera, part: tile.part, thumbnail: thumbnails.items[camera.id],
                                   recording: recorder.isRecording(camera)) {
                        onOpenLive(tile.part == .full ? .camera(camera.id) : .part(camera.id, tile.part))
                    }
                }
            }
        }
    }
}

private struct HomeCameraTile: View {
    let camera: Camera
    let part: SplitPart
    let thumbnail: Thumbnail?
    let recording: Bool
    let action: () -> Void

    @Environment(\.calendar) private var calendar
    private var title: String { camera.title(for: part) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.xs) {
                picture
                HStack(spacing: Space.s) {
                    Text(title).font(AppFont.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    if recording {
                        Text("Gravando no Mac").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .accessibilityHidden(true) // lido uma vez só, como valor do botão
                    }
                }
            }
        }
        .buttonStyle(.hoverZoom)
        .help(String(localized: "Ver \(title) ao vivo"))
        .accessibilityValue(recording ? String(localized: "Gravando no Mac") : "")
    }

    /// Sempre 16:9: imagem de outra proporção aparece inteira, sobre o fundo dos vídeos ao vivo.
    private var picture: some View {
        Theme.canvas
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image = thumbnail?.image {
                    ThumbnailImage(image: image, part: part).accessibilityHidden(true)
                }
            }
            .overlay { TimelineView(.everyMinute) { context in state(now: context.date) } }
            .overlay(alignment: .topTrailing) {
                if recording {
                    Circle().fill(.red).frame(width: 9, height: 9).padding(Space.s).accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Theme.stroke))
    }

    /// O que vai por cima da imagem: o problema, a hora de uma imagem antiga ou, sem nenhuma, "Carregando…".
    @ViewBuilder
    private func state(now: Date) -> some View {
        let problem = thumbnail?.problem
        let note = HomeRules.imageNote(date: thumbnail?.date, problem: problem, now: now, calendar: calendar)
        if let problem {
            VStack(spacing: Space.xs) {
                Image(systemName: problem == .noAnswer ? "wifi.slash" : "lock.fill").font(.title2)
                Text(HomeRules.problemText(problem)).font(AppFont.heading)
                if let note { Text(note).font(.caption) }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.6))
        } else if thumbnail?.image == nil {
            VStack(spacing: Space.s) {
                CameraGlyph(size: 28)
                Text("Carregando…").font(.caption)
            }
            .foregroundStyle(.secondary)
        } else if let note {
            Text(note)
                .font(.caption)
                .foregroundStyle(.white)
                .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                .background(.black.opacity(0.65), in: Capsule())
                .padding(Space.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

/// A imagem inteira ou, na câmera dividida, só a metade do quadro.
struct ThumbnailImage: View {
    let image: NSImage
    let part: SplitPart

    var body: some View {
        GeometryReader { proxy in
            let shown = Self.size(of: image.size, part: part, in: proxy.size)
            Image(nsImage: image)
                .resizable()
                .frame(width: shown.width, height: part == .full ? shown.height : shown.height * 2)
                .frame(width: shown.width, height: shown.height, alignment: part == .bottom ? .bottom : .top)
                .clipped()
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// Tamanho do que aparece, sem deformar nem cortar.
    static func size(of image: CGSize, part: SplitPart, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return box }
        let height = part == .full ? image.height : image.height / 2
        let scale = min(box.width / image.width, box.height / height)
        return CGSize(width: image.width * scale, height: height * scale)
    }
}
