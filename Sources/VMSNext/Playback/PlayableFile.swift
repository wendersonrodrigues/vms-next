import Foundation

/// Um arquivo que o app acabou de baixar, pronto para tocar: exatamente ele, e não outra cópia da mesma gravação.
struct PlayableFile {
    /// No arquivo junto, uma gravação só do app, do início do primeiro vídeo ao fim do último: o equipamento não a conhece.
    let recording: Recording
    let camera: Camera
    let url: URL
    /// Hora da gravação em cada ponto do MP4.
    let times: RecordingTimeMap?
    /// O vídeo que a lista Arquivos marca.
    let listed: Recording
    /// Vários vídeos num arquivo só.
    var isMerged: Bool { recording.id != listed.id }

    init(_ recording: Recording, camera: Camera, url: URL, times: RecordingTimeMap?) {
        self.recording = recording
        self.camera = camera
        self.url = url
        self.times = times
        listed = recording
    }

    /// Sem nenhum vídeo não há arquivo.
    init?(merged recordings: [Recording], id: UUID, camera: Camera, url: URL, times: RecordingTimeMap?) {
        guard let first = recordings.first, let last = recordings.last else { return nil }
        // O tipo vem do nome; com tipos misturados, nenhum.
        let kind = recordings.allSatisfy { $0.kind == first.kind } ? first.kind : .other
        recording = Recording(fileName: "\(id.uuidString)[\(kind.rawValue)]", begin: first.begin, end: last.end,
                              sizeKB: recordings.reduce(0) { $0 + $1.sizeKB }, channel: first.channel, stream: first.stream)
        self.camera = camera
        self.url = url
        self.times = times
        listed = first
    }
}
