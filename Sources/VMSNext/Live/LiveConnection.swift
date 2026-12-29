import SwiftUI

extension StreamLease {
    /// As duas metades dividem o vídeo: só o primeiro quadro (ou um pedido explícito) conecta.
    @MainActor
    func start(_ camera: Camera, quality: StreamQuality, store: CameraStore, force: Bool = false) {
        guard force || stream.status == .idle else { return }
        stream.start(camera: camera, quality: quality, password: store.password(for: camera),
                     source: store.resolvedLiveSource(for: camera))
    }
}

extension View {
    /// Ciclo do vídeo ao vivo de um quadro ou da tela única: conecta ao aparecer, solta ao sumir, reconecta
    /// quando a senha muda e descobre se a câmera tem PTZ e, se pedido, se dá para falar por ela.
    func liveConnection(_ lease: StreamLease, camera: Camera, quality: StreamQuality, part: SplitPart,
                        ptz: HoverFlag, talk: HoverFlag? = nil) -> some View {
        modifier(LiveConnection(lease: lease, camera: camera, quality: quality, part: part, ptz: ptz, talk: talk))
    }
}

private struct LiveConnection: ViewModifier {
    let lease: StreamLease
    let camera: Camera
    let quality: StreamQuality
    let part: SplitPart
    let ptz: HoverFlag
    let talk: HoverFlag?

    @EnvironmentObject private var store: CameraStore

    func body(content: Content) -> some View {
        content
            .onAppear {
                let first = LiveStreamHub.shared.acquire(lease.key, name: camera.title(for: part))
                lease.start(camera, quality: quality, store: store, force: first)
            }
            .onDisappear { LiveStreamHub.shared.release(lease.key) }
            .onChange(of: store.passwordRevision) { lease.start(camera, quality: quality, store: store, force: true) }
            .task(id: "\(camera.id)-\(camera.ptz)-\(camera.sameAs?.uuidString ?? "")-\(store.linkedChannel(for: camera)?.id.uuidString ?? "")") {
                ptz.on = await DeviceCapabilities.hasPTZ(camera, in: store.cameras)
                if let talk { talk.on = await DeviceCapabilities.hasTalk(camera) }
            }
    }
}
