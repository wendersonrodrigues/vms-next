import SwiftUI

/// "Câmeras agora": um quadro por câmera, com a última imagem dela. Só esta parte observa as miniaturas.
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: Space.m)], spacing: Space.m) {
                ForEach(ThumbnailQueue.cameras(from: store.cameras)) { camera in
                    HomeCameraTile(camera: camera, thumbnail: thumbnails.items[camera.id],
                                   recording: recorder.isRecording(camera)) {
                        onOpenLive(.camera(camera.id))
                    }
                }
            }
        }
    }
}

private struct HomeCameraTile: View {
    let camera: Camera
    let thumbnail: Thumbnail?
    let recording: Bool
    let action: () -> Void

    @Environment(\.calendar) private var calendar

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.xs) {
                picture
                HStack(spacing: Space.s) {
                    Text(camera.displayName).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                    if recording {
                        Text("Gravando no Mac").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            .accessibilityHidden(true) // lido uma vez só, como valor do botão
                    }
                }
            }
        }
        .buttonStyle(.hover)
        .help(String(localized: "Ver \(camera.displayName) ao vivo"))
        .accessibilityValue(recording ? String(localized: "Gravando no Mac") : "")
    }

    /// Sempre 16:9: imagem de outra proporção aparece inteira, sobre o fundo dos vídeos.
    private var picture: some View {
        Theme.stage
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image = thumbnail?.image {
                    Image(nsImage: image).resizable().scaledToFit().accessibilityHidden(true)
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
                Text(HomeRules.problemText(problem)).font(.headline)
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
            .foregroundStyle(.white.opacity(0.7))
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
