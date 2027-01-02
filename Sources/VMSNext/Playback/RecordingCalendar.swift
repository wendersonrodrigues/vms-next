import AppKit
import SwiftUI

/// Gravações já baixadas neste Mac (câmera, arquivo, dia/horário e onde o arquivo ficou), em
/// ~/Library/Application Support/VMSNext/downloaded-recordings.json. Só contam as que o arquivo ainda existe.
@MainActor
final class DownloadedRecordings: ObservableObject {
    struct Item: Codable, Hashable {
        let cameraID: Camera.ID
        let fileName: String
        let begin: Date
        let end: Date
        let path: String
        /// Stream e foto entram na chave; arquivos antigos (sem esses campos) eram todos do principal.
        var stream: Int? = nil
        var photo: Bool? = nil
        /// Hora da gravação em cada ponto do MP4 (nil = baixado antes de ela ser guardada).
        var times: RecordingTimeMap? = nil
        /// nil = MP4, o dos arquivos antigos.
        var format: DownloadFormat? = nil

        var key: String { DownloadedRecordings.key(cameraID, begin, stream: stream ?? 0, photo: photo ?? false) }
    }

    /// Mesma chave das tags (câmera + início), com o stream extra e as fotos à parte.
    nonisolated static func key(_ cameraID: Camera.ID, _ begin: Date, stream: Int, photo: Bool) -> String {
        RecordingTags.key(cameraID, begin) + (stream == 0 ? "" : "|s\(stream)") + (photo ? "|jpg" : "")
    }

    private static func key(_ recording: Recording, _ camera: Camera) -> String {
        key(camera.id, recording.begin, stream: recording.stream, photo: recording.isPhoto)
    }

    static let shared = DownloadedRecordings()

    @Published private(set) var items: [String: Item] = [:] {
        didSet { names = [:] }
    }
    /// `downloadedFiles` já calculado por câmera: o disco só é olhado quando a lista ou os baixados mudam.
    private var names: [Camera.ID: (list: [Recording], files: Set<String>)] = [:]

    private let fileURL: URL

    /// `fileURL` só muda nos testes, para não tocar no arquivo de verdade.
    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("VMSNext", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("downloaded-recordings.json")
        }()
        if let data = try? Data(contentsOf: self.fileURL),
           let saved = try? JSONDecoder().decode([Item].self, from: data)
        {
            // Esquece os arquivos que foram apagados ou movidos.
            let existing = saved.filter { FileManager.default.fileExists(atPath: $0.path) }
            items = Dictionary(existing.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
            if existing.count != saved.count { save() }
        }
    }

    func mark(_ recording: Recording, camera: Camera, url: URL, times: RecordingTimeMap? = nil, format: DownloadFormat? = nil) {
        items[Self.key(recording, camera)] = Item(cameraID: camera.id, fileName: recording.fileName,
                                                  begin: recording.begin, end: recording.end, path: url.path,
                                                  stream: recording.stream, photo: recording.isPhoto, times: times, format: format)
        save()
    }

    /// Arquivo baixado desta gravação, se ainda existir no Mac.
    func file(of recording: Recording, camera: Camera) -> URL? {
        guard let item = items[Self.key(recording, camera)],
              FileManager.default.fileExists(atPath: item.path) else { return nil }
        return URL(fileURLWithPath: item.path)
    }

    func times(of recording: Recording, camera: Camera) -> RecordingTimeMap? { items[Self.key(recording, camera)]?.times }

    /// O formato do arquivo no Mac, como a lista mostra. Não olha o disco.
    func formatName(of recording: Recording, camera: Camera) -> String? {
        guard let item = items[Self.key(recording, camera)] else { return nil }
        // Pela extensão: é ela que diz o codec do original.
        let ext = (item.path as NSString).pathExtension.uppercased()
        return ["H264": "H.264", "H265": "H.265"][ext] ?? ext
    }

    /// Baixada quando ainda estava gravando: o arquivo do equipamento cresceu depois, e vale baixar de novo.
    func isPartial(_ recording: Recording, camera: Camera) -> Bool {
        grew(recording, camera: camera) && file(of: recording, camera: camera) != nil
    }

    /// O mesmo que `isPartial`, sem olhar o disco: para quem já sabe que o arquivo está no Mac.
    func grew(_ recording: Recording, camera: Camera) -> Bool {
        guard !recording.isPhoto, let item = items[Self.key(recording, camera)] else { return false }
        return recording.end.timeIntervalSince(item.end) > 2
    }

    /// Nomes dos arquivos do dia que já estão no Mac (para o tom mais claro na linha do tempo e o filtro "só baixados").
    func downloadedFiles(in recordings: [Recording], camera: Camera) -> Set<String> {
        if let known = names[camera.id], known.list == recordings { return known.files }
        let files = Set(recordings.filter { file(of: $0, camera: camera) != nil }.map(\.fileName))
        names[camera.id] = (recordings, files)
        return files
    }

    /// Gravações do Mac num dia (o do início), montadas do que foi guardado ao baixar. `sizeKB` nil = o arquivo sumiu.
    nonisolated static func recordings(from items: [Item], camera: Camera, day: Date, stream: Int, photos: Bool,
                                       sizeKB: (Item) -> Int?) -> [Recording]
    {
        items.filter {
            $0.cameraID == camera.id && ($0.stream ?? 0) == stream && ($0.photo ?? false) == photos
                && Calendar.current.isDate($0.begin, inSameDayAs: day)
        }
        .compactMap { item in
            sizeKB(item).map {
                Recording(fileName: item.fileName, begin: item.begin, end: item.end, sizeKB: $0,
                          channel: camera.channel - 1, stream: stream)
            }
        }
        .sorted { ($0.begin, $0.fileName) < ($1.begin, $1.fileName) }
    }

    /// Os do Mac neste dia, só com arquivos que ainda existem. Cada busca passa por aqui e confere o disco de novo.
    func recordings(camera: Camera, day: Date, stream: Int, photos: Bool) -> [Recording] {
        names = [:]
        return Self.recordings(from: Array(items.values), camera: camera, day: day, stream: stream, photos: photos) { item in
            let attributes = try? FileManager.default.attributesOfItem(atPath: item.path)
            return (attributes?[.size] as? Int).map { $0 / 1024 }
        }
    }

    /// Dias do mês (1…31) com algum vídeo desta câmera baixado.
    func days(camera: Camera, month: Date) -> Set<Int> {
        let calendar = Calendar.current
        return Set(items.values.filter { $0.cameraID == camera.id && calendar.isDate($0.begin, equalTo: month, toGranularity: .month) }
            .map { calendar.component(.day, from: $0.begin) })
    }

    private func save() {
        let data = try? JSONEncoder().encode(Array(items.values).sorted { $0.begin < $1.begin })
        try? data?.write(to: fileURL, options: .atomic)
    }
}

extension DVRIPClient {
    /// Dias do mês com gravação (OPSCalendar, como o H264_DVR_SearchCalendar do VMS antigo): o equipamento
    /// devolve uma máscara com um bit por dia (bit 0 = dia 1). Vale para o equipamento todo, não por canal.
    func recordingDays(year: Int, month: Int) async throws -> Set<Int> {
        let response = try await command(code: 1446, name: "OPSCalendar", payload: [
            "Year": year, "Month": month, "FileType": "h264", "Event": "*", "Rev": "",
        ])
        let body = response["OPSCalendar"] as? [String: Any] ?? response
        let mask: Int
        if let number = body["Mask"] as? Int {
            mask = number
        } else if let text = body["Mask"] as? String {
            mask = Int(text.replacingOccurrences(of: "0x", with: ""), radix: text.hasPrefix("0x") ? 16 : 10) ?? 0
        } else {
            mask = 0
        }
        return Set((1 ... 31).filter { mask & (1 << ($0 - 1)) != 0 })
    }
}

/// Mês mostrado no calendário e os dias com gravação de cada mês já consultado.
@MainActor
final class RecordingCalendarState: ObservableObject {
    @Published var month: Date
    @Published private(set) var recordedDays: [String: Set<Int>] = [:]
    @Published private(set) var loading = false

    init(day: Date) { month = day }

    static func key(_ month: Date, camera: Camera) -> String {
        let parts = Calendar.current.dateComponents([.year, .month], from: month)
        return "\(camera.id.uuidString)-\(parts.year ?? 0)-\(parts.month ?? 0)"
    }

    func load(camera: Camera) async {
        let key = Self.key(month, camera: camera)
        guard recordedDays[key] == nil else { return }
        loading = true
        defer { loading = false }
        let parts = Calendar.current.dateComponents([.year, .month], from: month)
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            recordedDays[key] = try await client.recordingDays(year: parts.year ?? 0, month: parts.month ?? 0)
        } catch {
            // Equipamento sem a consulta: o calendário funciona, só sem as marcas.
            recordedDays[key] = []
        }
    }
}

/// Calendário do mês: dias com gravação em azul claro, dias com vídeo baixado com um tom verde,
/// o dia escolhido em azul cheio. Dias futuros ficam apagados.
struct RecordingCalendar: View {
    let camera: Camera
    let selected: Date
    let onSelect: (Date) -> Void

    @StateObject private var state: RecordingCalendarState
    @ObservedObject private var downloaded = DownloadedRecordings.shared

    init(camera: Camera, selected: Date, onSelect: @escaping (Date) -> Void) {
        self.camera = camera
        self.selected = selected
        self.onSelect = onSelect
        _state = StateObject(wrappedValue: RecordingCalendarState(day: selected))
    }

    private let calendar = Calendar.current
    private let cell: CGFloat = 32

    var body: some View {
        VStack(spacing: Space.s) {
            header
            weekdays
            grid
            Divider()
            legend
        }
        .padding(Space.m)
        .frame(width: cell * 7 + Space.m * 2 + 6 * 2)
        .task(id: RecordingCalendarState.key(state.month, camera: camera)) { await state.load(camera: camera) }
    }

    private var header: some View {
        HStack {
            Text(state.month.formatted(.dateTime.month(.wide).year())).font(AppFont.heading)
            if state.loading { ProgressView().controlSize(.mini) }
            Spacer()
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
                .help("Mês anterior")
                .accessibilityLabel("Mês anterior")
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .disabled(calendar.isDate(state.month, equalTo: Date(), toGranularity: .month))
                .help("Próximo mês")
                .accessibilityLabel("Próximo mês")
        }
    }

    private var weekdays: some View {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return HStack(spacing: 2) {
            ForEach(0 ..< 7, id: \.self) { index in
                Text(symbols[(index + first) % 7])
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: cell)
            }
        }
    }

    private var grid: some View {
        let days = monthDays
        // Uma vez por desenho (percorre todos os baixados); não guardar entre desenhos, para o download novo aparecer.
        let savedDays = downloaded.days(camera: camera, month: state.month)
        return VStack(spacing: 2) {
            ForEach(0 ..< days.count / 7, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0 ..< 7, id: \.self) { column in
                        if let date = days[row * 7 + column] { dayCell(date, savedDays: savedDays) } else { Color.clear.frame(width: cell, height: cell) }
                    }
                }
            }
        }
    }

    private func dayCell(_ date: Date, savedDays: Set<Int>) -> some View {
        let day = calendar.component(.day, from: date)
        let recorded = state.recordedDays[RecordingCalendarState.key(state.month, camera: camera)]?.contains(day) ?? false
        let saved = savedDays.contains(day)
        let isSelected = calendar.isDate(date, inSameDayAs: selected)
        let future = date > Date()
        let isToday = calendar.isDateInToday(date)
        return Button {
            onSelect(date)
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: Radius.small)
                    .fill(isSelected ? Theme.accentFill
                          : saved ? Theme.success.opacity(0.28)
                          : recorded ? Theme.accent.opacity(0.18) : Color.clear)
                RoundedRectangle(cornerRadius: Radius.small)
                    .strokeBorder(isToday && !isSelected ? Theme.accent : Color.clear, lineWidth: 1)
                Text("\(day)")
                    .font(AppFont.body.weight(recorded || saved ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.white : future ? Color.secondary.opacity(0.5) : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if saved {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(isSelected ? Color.white : Theme.success)
                        .padding(.bottom, 2)
                }
            }
            .frame(width: cell, height: cell)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(dayDescription(date, recorded: recorded, saved: saved))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var legend: some View {
        HStack(spacing: Space.m) {
            legendItem(Theme.accent.opacity(0.18), String(localized: "Com gravação"))
            legendItem(Theme.success.opacity(0.28), String(localized: "Baixado no Mac"))
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func legendItem(_ color: Color, _ title: String) -> some View {
        HStack(spacing: Space.xs) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(title)
        }
    }

    /// Dias do mês na grade, com vazios antes do dia 1 (conforme o primeiro dia da semana) e no fim.
    private var monthDays: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: state.month),
              let count = calendar.range(of: .day, in: .month, for: state.month)?.count else { return [] }
        let leading = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: leading)
        days += (0 ..< count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private func shiftMonth(_ value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: state.month) { state.month = min(next, Date()) }
    }

    private func dayDescription(_ date: Date, recorded: Bool, saved: Bool) -> String {
        var text = date.formatted(date: .complete, time: .omitted)
        if recorded { text += ", " + String(localized: "com gravação") }
        if saved { text += ", " + String(localized: "baixado no Mac") }
        return text
    }
}
