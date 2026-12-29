import AppKit
import AVFoundation
import SwiftUI

/// Aviso curto do ao vivo ("Foto salva: …" ou o erro), que some sozinho depois de 4 s.
@MainActor
final class LiveNotice: ObservableObject {
    @Published private(set) var text: String?
    private var dismissal: Task<Void, Never>?

    /// Mostra o aviso e o anuncia no VoiceOver; um aviso novo recomeça a contagem.
    func show(_ text: String) {
        self.text = text
        AccessibilityNotification.Announcement(text).post()
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.text = nil
        }
    }

    /// Liga ou desliga a gravação no Mac; se ela não começar, o aviso diz por quê.
    func toggleRecording(_ camera: Camera) {
        let recorder = LocalRecorder.shared
        let wasRecording = recorder.isRecording(camera)
        recorder.toggle(camera)
        if !wasRecording, !recorder.isRecording(camera), let error = recorder.lastError { show(error) }
    }

    /// Foto do que está na tela (com zoom, só a parte ampliada), na pasta de fotos das Preferências.
    func takePhoto(title: String, renderer: AVSampleBufferVideoRenderer, zoom: DigitalZoom?, crop: SplitPart) {
        let zoomed = zoom.map { $0.scale > 1 && $0.viewSize.width > 0 && $0.viewSize.height > 0 } ?? false
        let name = "\(title) \(AppPreferences.stamp(Date()))\(zoomed ? " zoom" : "")"
        do {
            // nil: a pessoa cancelou o salvamento.
            guard let url = try FrameSnapshot.save(from: renderer, name: name, zoom: zoomed ? zoom : nil, crop: crop) else { return }
            NSSound(named: "Grab")?.play()
            show(String(localized: "Foto salva: \(url.lastPathComponent)"))
        } catch {
            show(error.localizedDescription)
        }
    }
}

/// A caixa do aviso sobre o vídeo (mosaico e tela única).
struct LiveNoticeBox: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .background(RoundedRectangle(cornerRadius: Radius.small).fill(Color.black.opacity(0.8)))
            .padding(Space.s)
            .allowsHitTesting(false)
    }
}
