import Foundation

/// Quem pega um quadro por vez (nos testes, um falso).
@MainActor
protocol CoverGrabbing: AnyObject {
    func grab(_ recording: Recording, camera: Camera) async -> CoverGrab
    /// Solta o equipamento agora, sem esperar.
    func abandon()
}

extension CoverGrabber: CoverGrabbing {}

/// O que a tabela do plano manda fazer com o tempo medido.
enum CoverVerdict: Equatable { case wholeDay, alarmsOnly, noButton, measureAgain }

enum CoverMeasureRules {
    /// Até `count` vídeos fora do Mac, espalhados pelo dia, com o primeiro e o último.
    static func sample(_ recordings: [Recording], saved: Set<String>, count: Int = 10) -> [Recording] {
        let videos = recordings.filter { !$0.isPhoto && !saved.contains($0.fileName) }.sorted { $0.begin < $1.begin }
        guard videos.count > count, count > 1 else { return Array(videos.prefix(max(count, 0))) }
        return (0 ..< count).map { videos[Int((Double($0 * (videos.count - 1)) / Double(count - 1)).rounded())] }
    }

    /// `times`: só os que deram certo.
    static func verdict(times: [TimeInterval], failures: Int) -> CoverVerdict {
        guard failures < 3, !times.isEmpty else { return .measureAgain }
        let average = times.reduce(0, +) / Double(times.count)
        if average <= 1.5 { return .wholeDay }
        return average <= 5 ? .alarmsOnly : .noButton
    }

    /// Há download na fila ou em andamento no equipamento desta câmera.
    static func downloading(_ camera: Camera, jobs: [(device: String, state: RecordingDownload.State)]) -> Bool {
        let device = "\(camera.host):\(camera.dvripPort)"
        return jobs.contains { $0.device == device && $0.state.isPending }
    }

    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0 ... 2))) }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return total < 60 ? "\(total) s" : "\(total / 60) min \(total % 60) s"
    }

    /// O texto do resultado. Não leva nome, endereço, usuário nem arquivo.
    static func report(_ rows: [(Recording, CoverGrab)], day: [Recording], camera: Camera,
                       began: Date, ended: Date) -> String
    {
        let videos = day.filter { !$0.isPhoto }
        let events = videos.filter { $0.kind == .alarm || $0.kind == .motion }.count
        let source = camera.group == nil ? String(localized: "Cartão") : String(localized: "NVR")
        let first = rows.first?.0 ?? videos.first
        let date = first.map { String(DeviceTime.string($0.begin).prefix(10)) } ?? "—"
        let stream = first?.stream == 1 ? String(localized: "Extra") : String(localized: "Principal")
        func clock(_ date: Date) -> String { String(DeviceTime.string(date).suffix(8)) }
        func count(_ n: Int) -> String {
            n == 1 ? String(localized: "1 vídeo") : String(localized: "\(n) vídeos")
        }

        var lines = [
            String(localized: "Medição das miniaturas"),
            String(localized: "Origem: \(source) · canal \(camera.channel) · dia \(date) · stream \(stream) · \(count(videos.count)) no dia"),
            String(localized: "Início: \(clock(began)) · fim: \(clock(ended))"),
            "",
        ]
        var times: [TimeInterval] = []
        for (recording, grab) in rows {
            let size = "\(number(Double(recording.sizeKB) / 1024)) MB"
            var line = "\(clock(recording.begin)) · \(recording.kind.label) · \(size)"
            if let firstData = grab.firstData {
                line += " · " + String(localized: "primeiro dado \(number(firstData)) s")
            }
            switch grab.outcome {
            case .image:
                times.append(grab.total)
                line += " · " + String(localized: "total \(number(grab.total)) s")
            case .timeout:
                line += " · " + String(localized: "falhou: sem quadro no tempo limite (\(number(grab.total)) s)")
            case let .failed(message):
                line += " · " + String(localized: "falhou: \(hidingAddresses(message, host: camera.host))")
            case .cancelled:
                continue
            }
            lines.append(line)
        }

        let failures = rows.count - times.count
        lines.append("")
        if !times.isEmpty {
            let average = times.reduce(0, +) / Double(times.count)
            lines += [
                String(localized: "Média: \(number(average)) s"),
                String(localized: "Mais rápido: \(number(times.min() ?? 0)) s"),
                String(localized: "Mais lento: \(number(times.max() ?? 0)) s"),
            ]
        }
        lines.append(String(localized: "Falhas: \(failures) de \(rows.count)"))
        if !times.isEmpty {
            let average = times.reduce(0, +) / Double(times.count)
            lines += [
                String(localized: "Previsão para o dia inteiro (\(count(videos.count))): \(duration(average * Double(videos.count)))"),
                String(localized: "Previsão só para alarmes e movimentos (\(count(events))): \(duration(average * Double(events)))"),
            ]
        }
        switch verdict(times: times, failures: failures) {
        case .wholeDay: lines.append(String(localized: "Resultado: botão para o dia inteiro."))
        case .alarmsOnly: lines.append(String(localized: "Resultado: botão só para alarmes e movimentos."))
        case .noButton: lines.append(String(localized: "Resultado: sem botão."))
        case .measureAgain: lines.append(String(localized: "Resultado: falhou demais, meça de novo."))
        }
        return lines.joined(separator: "\n")
    }

    /// A mensagem da rede pode trazer o endereço do equipamento.
    private static func hidingAddresses(_ message: String, host: String) -> String {
        let hidden = String(localized: "(endereço)")
        return message
            .replacingOccurrences(of: host, with: hidden, options: .caseInsensitive)
            .replacingOccurrences(of: #"\b\d{1,3}(\.\d{1,3}){3}\b"#, with: hidden, options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ")
    }
}

/// Mede o tempo do primeiro quadro em alguns vídeos do dia, uma conexão por vez.
@MainActor
final class CoverMeasure: ObservableObject {
    /// nil = parada.
    @Published private(set) var progress: (done: Int, total: Int)?

    private let grabber: any CoverGrabbing
    /// Muda a cada `stop()`: a medição antiga se abandona.
    private var generation = 0
    /// A última pedida; a seguinte espera ela acabar.
    private var last: Task<String?, Never>?
    private var camera: Camera?

    init(grabber: (any CoverGrabbing)? = nil) {
        self.grabber = grabber ?? CoverGrabber()
    }

    /// O texto do resultado; nil = cancelada.
    func run(_ recordings: [Recording], saved: Set<String>, camera: Camera) async -> String? {
        stop()
        let token = generation
        let chosen = CoverMeasureRules.sample(recordings, saved: saved)
        self.camera = camera
        progress = (0, chosen.count)
        let previous = last
        let task = Task { () -> String? in
            _ = await previous?.value
            return await measure(chosen, day: recordings, camera: camera, token: token)
        }
        last = task
        let text = await task.value
        guard token == generation else { return nil }
        progress = nil
        return text
    }

    /// Solta o equipamento na mesma volta, sem esperar.
    func stop() {
        generation += 1
        grabber.abandon()
        if progress != nil { progress = nil }
    }

    /// Um download do mesmo equipamento para a medição.
    func downloadsChanged(_ jobs: [(device: String, state: RecordingDownload.State)]) {
        guard progress != nil, let camera, CoverMeasureRules.downloading(camera, jobs: jobs) else { return }
        stop()
    }

    private func measure(_ chosen: [Recording], day: [Recording], camera: Camera, token: Int) async -> String? {
        let began = Date()
        var rows: [(Recording, CoverGrab)] = []
        for recording in chosen {
            guard token == generation else { return nil }
            let grab = await grabber.grab(recording, camera: camera)
            guard token == generation, grab.outcome != .cancelled else { return nil }
            rows.append((recording, grab))
            progress = (rows.count, chosen.count)
        }
        guard token == generation else { return nil }
        return CoverMeasureRules.report(rows, day: day, camera: camera, began: began, ended: Date())
    }
}
