import Foundation
import Testing
@testable import VMSNext

/// O que a lista Arquivos mostra de cada vídeo pedido (decisão 76).
@MainActor
struct FileSituationTests {
    private func situation(_ state: RecordingDownload.State? = nil, progress: Double = 0, position: Int? = nil,
                           video: Bool = false, failed: DownloadFailure? = nil, saved: Bool = false,
                           partial: Bool = false) -> FileSituation
    {
        FileSituation.of(job: state, progress: progress, position: position, waitsForVideo: video, failed: failed,
                         saved: saved, partial: partial, format: .mp4)
    }

    @Test func queuedShowsPlaceAndFormat() {
        let second = situation(.waiting, position: 2)
        #expect(second.text == "Na fila, 2º · MP4")
        #expect(second.icon == .clock)
    }

    @Test func heldByTheVideoSaysSo() {
        let first = situation(.waiting, position: 1, video: true)
        #expect(first.text == "Na fila, 1º · espera o vídeo · MP4")
        #expect(first.icon == .clock)
    }

    @Test func downloadingShowsPercent() {
        let running = situation(.running, progress: 0.43)
        #expect(running.text == "Baixando 43% · MP4")
        // O VoiceOver ouve de 10 em 10.
        #expect(running.spoken == "Baixando 40% · MP4")
        #expect(running.icon == .ring)
    }

    @Test func droppedWillRetry() {
        let dropped = situation(.retrying(attempt: 2), progress: 0.6)
        #expect(dropped.text == "Vai tentar de novo · MP4")
        #expect(dropped.icon == .warning)
    }

    @Test func failedOffersRetry() {
        let failed = situation(failed: .cut)
        #expect(failed.text == "Falhou")
        #expect(failed.icon == .retry)
    }

    @Test func untouchedFilesStayAsToday() {
        #expect(situation() == FileSituation(text: nil, spoken: nil, icon: .download))
        #expect(situation(saved: true).icon == .done)
        #expect(situation(saved: true).text == nil)
        // Incompleto: baixar de novo.
        #expect(situation(saved: true, partial: true).icon == .download)
        // Baixando outra cópia de um que já está no Mac: vale o download.
        #expect(situation(.waiting, position: 1, saved: true).icon == .clock)
        // Uma falha antiga não esconde o arquivo que está no Mac.
        #expect(situation(failed: .cut, saved: true).icon == .done)
    }

    /// A lista Downloads diz o mesmo formato.
    @Test func downloadsListShowsTheFormat() {
        func text(_ state: RecordingDownload.State, video: Bool = false) -> String {
            DownloadRowContent.of(state, progress: 0.43, speed: nil, remainingBytes: 0, seconds: 15, position: 2,
                                  waitsForVideo: video, canRetry: false, format: .mp4).text
        }
        #expect(text(.waiting) == "Na fila, 2º · MP4")
        #expect(text(.waiting, video: true) == "Espera o vídeo que está tocando · MP4")
        #expect(text(.running) == "43% · MP4")
        #expect(text(.retrying(attempt: 1)).hasSuffix(" · MP4"))
        #expect(text(.finished) == "Concluído · MP4")
        #expect(text(.cancelled) == "Cancelado")
    }

    @Test func positionFollowsTheQueue() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        func text(_ number: Int) -> String? {
            FileRequest(bench.video(number), camera: bench.a, queue: bench.queue).situation(saved: false, partial: false).text
        }
        bench.add(3, bench.a)
        let first = try await bench.opened(1)
        #expect(text(0) == "Baixando 0% · MP4")
        #expect(text(1) == "Na fila, 1º · MP4")
        #expect(text(2) == "Na fila, 2º · MP4")

        bench.queue.cancel(bench.queue.jobs[0])
        #expect(first.stopped)
        await bench.advance(3)
        _ = try await bench.opened(2)
        #expect(text(0) == nil)
        #expect(text(1) == "Baixando 0% · MP4")
        #expect(text(2) == "Na fila, 1º · MP4")
    }

    /// O vídeo começa ou para sem mudar a ordem: a lista precisa saber.
    @Test func placesAnnounceTheVideo() async throws {
        let bench = QueueBench()
        defer { bench.close() }
        bench.queue.setPlaying(device: DeviceTurns.key(bench.b))
        bench.add(1, bench.b)
        var notices = 0
        let watch = bench.queue.places.objectWillChange.sink { notices += 1 }
        defer { watch.cancel() }
        bench.add(1, bench.a, from: 1)
        _ = try await bench.opened(1)
        let before = notices
        bench.queue.setPlaying(device: nil)
        #expect(notices > before)
    }
}
