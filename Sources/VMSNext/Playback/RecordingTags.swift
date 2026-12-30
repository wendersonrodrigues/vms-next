import SwiftUI

/// Uma gravação com tags. Guarda o dia, o horário e o tipo, para achar o vídeo de novo depois,
/// mesmo de outro dia (a busca no equipamento é por dia).
struct TaggedRecording: Codable, Hashable, Identifiable {
    var id: String { RecordingTags.key(cameraID, begin) }
    let cameraID: Camera.ID
    let fileName: String
    let begin: Date
    let end: Date
    var tags: [String]
    /// Instantes marcados em cada tag, em segundos inteiros desde o início da gravação. A tag continua valendo para
    /// o arquivo todo. Opcional: o arquivo sem o campo abre igual, e vazio ele não vai para o JSON.
    var moments: [String: [TimeInterval]]? = nil

    var kind: Recording.Kind {
        Recording(fileName: fileName, begin: begin, end: end, sizeKB: 0, channel: 0).kind
    }

    /// Põe a tag e, com instante, marca também aquele segundo (o mesmo segundo não repete).
    mutating func add(_ tag: String, at second: TimeInterval?) {
        if !tags.contains(tag) { tags.append(tag) }
        guard let second = second.map({ $0.rounded(.down) }) else { return }
        var list = moments?[tag] ?? []
        guard !list.contains(second) else { return }
        list.append(second)
        moments = (moments ?? [:]).merging([tag: list.sorted()]) { _, new in new }
    }

    /// Tira a tag e os instantes dela.
    mutating func remove(_ tag: String) {
        tags.removeAll { $0 == tag }
        moments?[tag] = nil
        if moments?.isEmpty == true { moments = nil }
    }

    /// Tira uma marca; a tag fica no arquivo, mesmo sem nenhuma.
    mutating func removeMoment(_ tag: String, at second: TimeInterval) {
        guard var list = moments?[tag] else { return }
        list.removeAll { $0 == second.rounded(.down) }
        moments?[tag] = list.isEmpty ? nil : list
        if moments?.isEmpty == true { moments = nil }
    }

    /// Segundo inteiro do vídeo naquele horário, dentro da gravação; nil sem horário.
    static func instant(_ clock: Date?, in recording: Recording) -> TimeInterval? {
        guard let clock else { return nil }
        let length = max(recording.end.timeIntervalSince(recording.begin), 0)
        return min(max(clock.timeIntervalSince(recording.begin), 0), length).rounded(.down)
    }
}

/// Uma marca na linha do tempo: a tag num instante da gravação.
struct TagMoment: Identifiable, Equatable {
    let recording: Recording
    let tag: String
    let date: Date

    var id: String { "\(recording.id)|\(tag)|\(Int(second))" }
    /// Segundos desde o início da gravação.
    var second: TimeInterval { date.timeIntervalSince(recording.begin).rounded() }
    /// "Entrega, 14:32:08".
    @MainActor var title: String { "\(tag), \(RecordingTimeline.clockText(date))" }

    /// As marcas dos vídeos da lista, por horário. Fotos ficam de fora: a de mesmo início repetiria as do vídeo.
    static func list(in recordings: [Recording], items: [String: TaggedRecording], cameraID: Camera.ID) -> [TagMoment] {
        recordings.filter { !$0.isPhoto }.flatMap { recording -> [TagMoment] in
            let moments = items[RecordingTags.key(cameraID, recording.begin)]?.moments ?? [:]
            return moments.flatMap { tag, seconds in
                seconds.map { TagMoment(recording: recording, tag: tag, date: recording.begin.addingTimeInterval($0)) }
            }
        }
        .sorted { ($0.date, $0.tag, $0.recording.id) < ($1.date, $1.tag, $1.recording.id) }
    }
}

/// Uma linha da lista "vídeos com a tag": uma marca ou, sem marca nessa tag, o vídeo.
struct TagEntry: Identifiable, Equatable {
    let item: TaggedRecording
    /// Instante marcado, em segundos desde o início; nil = o vídeo desde o começo.
    let second: TimeInterval?

    var id: String { "\(item.id)|\(second.map { String(Int($0)) } ?? "")" }
    var date: Date { item.begin.addingTimeInterval(second ?? 0) }

    /// Do mais recente para o mais antigo.
    static func list(_ tag: String, in items: [TaggedRecording]) -> [TagEntry] {
        items.flatMap { item -> [TagEntry] in
            let seconds = item.moments?[tag] ?? []
            return seconds.isEmpty ? [TagEntry(item: item, second: nil)] : seconds.map { TagEntry(item: item, second: $0) }
        }
        .sorted { $0.date > $1.date }
    }
}

/// Tags das gravações, salvas em ~/Library/Application Support/VMSNext/recording-tags.json (só neste Mac).
@MainActor
final class RecordingTags: ObservableObject {
    static let shared = RecordingTags()

    @Published private(set) var items: [String: TaggedRecording] = [:]

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VMSNext", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("recording-tags.json")
    }()

    /// O arquivo existe e não abriu: antes de gravar por cima, guarda uma cópia ao lado.
    private var unreadable = false

    private init() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([TaggedRecording].self, from: data)
        {
            items = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } else {
            unreadable = true
        }
    }

    /// Cópia em "<nome>.bak" (ou "<nome>.2.bak"…, sem apagar uma cópia anterior); false = não deu para copiar.
    private nonisolated static func backUp(_ url: URL) -> Bool {
        var copy = url.appendingPathExtension("bak")
        var number = 2
        while FileManager.default.fileExists(atPath: copy.path) {
            copy = URL(fileURLWithPath: "\(url.path).\(number).bak")
            number += 1
        }
        return (try? FileManager.default.copyItem(at: url, to: copy)) != nil
    }

    /// Chave pela câmera e pelo início do trecho. O nome do arquivo não serve: enquanto a câmera ainda está
    /// gravando o trecho, o fim (que faz parte do nome) muda a cada busca.
    nonisolated static func key(_ cameraID: Camera.ID, _ begin: Date) -> String {
        "\(cameraID.uuidString)|\(Int(begin.timeIntervalSince1970.rounded()))"
    }

    /// Todas as tags já usadas, em ordem alfabética, com quantos vídeos cada uma tem.
    var allTags: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in items.values { for tag in item.tags { counts[tag, default: 0] += 1 } }
        return counts.map { (name: $0.key, count: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func tags(of recording: Recording, camera: Camera) -> [String] {
        items[Self.key(camera.id, recording.begin)]?.tags ?? []
    }

    /// Nomes dos arquivos do dia que têm tag (para marcar na linha do tempo).
    func taggedFiles(in recordings: [Recording], camera: Camera) -> Set<String> {
        Set(recordings.filter { !(items[Self.key(camera.id, $0.begin)]?.tags.isEmpty ?? true) }.map(\.fileName))
    }

    func moments(in recordings: [Recording], camera: Camera) -> [TagMoment] {
        TagMoment.list(in: recordings, items: items, cameraID: camera.id)
    }

    /// `second`: instante do vídeo a marcar (nil = a tag vale só para o arquivo).
    func add(_ tag: String, to recording: Recording, camera: Camera, at second: TimeInterval? = nil) {
        let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        // Reaproveita a grafia de uma tag que já existe ("Entrega" e "entrega" são a mesma).
        let existing = allTags.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let key = Self.key(camera.id, recording.begin)
        let old = items[key]
        var item = old ?? TaggedRecording(cameraID: camera.id, fileName: recording.fileName,
                                          begin: recording.begin, end: recording.end, tags: [])
        item.add(existing?.name ?? name, at: second)
        guard item != old else { return }
        items[key] = item
        save()
    }

    func remove(_ tag: String, from recording: Recording, camera: Camera) {
        let key = Self.key(camera.id, recording.begin)
        guard var item = items[key] else { return }
        item.remove(tag)
        items[key] = item.tags.isEmpty ? nil : item
        save()
    }

    func removeMoment(_ moment: TagMoment, camera: Camera) {
        let key = Self.key(camera.id, moment.recording.begin)
        guard var item = items[key] else { return }
        item.removeMoment(moment.tag, at: moment.second)
        items[key] = item
        save()
    }

    /// Vídeos com a tag, da câmera escolhida, do mais recente para o mais antigo.
    func recordings(with tag: String, camera: Camera) -> [TaggedRecording] {
        items.values.filter { $0.cameraID == camera.id && $0.tags.contains(tag) }.sorted { $0.begin > $1.begin }
    }

    private func save() {
        if unreadable {
            guard Self.backUp(fileURL) else { return }
            unreadable = false
        }
        let data = try? JSONEncoder().encode(Array(items.values).sorted { $0.begin < $1.begin })
        try? data?.write(to: fileURL, options: .atomic)
    }
}

/// O que a janelinha de tags guarda enquanto está aberta: nasce no clique que a abre, texto digitado e tag escolhida (ObservableObject no lugar de @State, que precisa do Xcode).
final class TagPopoverState: ObservableObject {
    @Published var query = ""
    /// Tag clicada: mostra os vídeos com ela.
    @Published var filter: String?
    /// O vídeo e o instante de quando a janelinha abriu: com ela aberta, o vídeo pode seguir ou passar ao próximo.
    let current: Recording?
    let second: TimeInterval?

    init(current: Recording?, second: TimeInterval?) {
        self.current = current
        self.second = second
    }
}

/// Janelinha de tags: as tags do vídeo que está tocando, um campo para adicionar ou buscar, e as tags que já
/// existem. Clicar numa tag lista os vídeos com ela (de qualquer dia), para abrir de novo.
struct RecordingTagsPopover: View {
    let camera: Camera
    /// Abre um vídeo da lista, no instante marcado (nil = desde o começo).
    let onOpen: (TaggedRecording, TimeInterval?) -> Void

    @ObservedObject private var tags = RecordingTags.shared
    @ObservedObject var state: TagPopoverState

    private var current: Recording? { state.current }

    /// Horário do instante guardado, como aparece na janelinha e nas marcas.
    private var instantText: String? {
        guard let current, let second = state.second else { return nil }
        return RecordingTimeline.clockText(current.begin.addingTimeInterval(second))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let filter = state.filter {
                taggedList(filter)
            } else {
                editor
            }
        }
        .padding(Space.l)
        .frame(width: 340)
    }

    // MARK: - Tags do vídeo e busca

    private var editor: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let current {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Este vídeo").font(AppFont.heading)
                    HStack(spacing: Space.xs) {
                        Circle().fill(current.kind.color).frame(width: 8, height: 8)
                        Text("\(current.kind.label) · \(timeRange(current.begin, current.end))")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if let instantText {
                        Label(String(localized: "Marcar às \(instantText)"), systemImage: "mappin")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.accent)
                            .help("A tag colocada aqui também marca este ponto do vídeo")
                    }
                }
                let mine = tags.tags(of: current, camera: camera)
                if mine.isEmpty {
                    Text("Sem tags ainda.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.xs) {
                            ForEach(mine, id: \.self) { tag in chip(tag, current: current) }
                        }
                    }
                }
            } else {
                Text("Toque um vídeo para colocar tags nele.")
                    .font(AppFont.body)
                    .foregroundStyle(.secondary)
            }

            TextField(current == nil ? String(localized: "Buscar tag") : String(localized: "Adicionar ou buscar tag"),
                      text: $state.query)
                .textFieldStyle(.roundedBorder)
                .onSubmit(addTyped)

            if let current, canCreate {
                Button {
                    addTyped()
                } label: {
                    Label(String(localized: "Criar a tag \"\(trimmedQuery)\""), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.link)
                .help("Criar a tag e colocar neste vídeo")
                .disabled(tags.tags(of: current, camera: camera).contains(trimmedQuery))
            }

            Divider()
            Text("Tags").font(AppFont.heading)
            if matches.isEmpty {
                Text(tags.allTags.isEmpty ? String(localized: "Nenhuma tag criada ainda.")
                                          : String(localized: "Nenhuma tag com esse nome."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: Space.xxs) {
                        ForEach(matches, id: \.name) { tag in tagRow(tag.name, count: tag.count) }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
    }

    private var trimmedQuery: String { state.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [(name: String, count: Int)] {
        let query = trimmedQuery
        guard !query.isEmpty else { return tags.allTags }
        return tags.allTags.filter { $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Mostra "Criar a tag" só quando o texto ainda não é uma tag existente.
    private var canCreate: Bool {
        !trimmedQuery.isEmpty && !tags.allTags.contains {
            $0.name.compare(trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    private func addTyped() {
        guard let current, !trimmedQuery.isEmpty else { return }
        tags.add(trimmedQuery, to: current, camera: camera, at: state.second)
        state.query = ""
    }

    private func chip(_ tag: String, current: Recording) -> some View {
        HStack(spacing: Space.xxs) {
            Image(systemName: "tag.fill").font(.system(size: 9))
            Text(tag)
            Button {
                tags.remove(tag, from: current, camera: camera)
            } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
            .help("Tirar a tag deste vídeo")
            .accessibilityLabel(String(localized: "Tirar a tag \(tag)"))
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white)
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xxs + 1)
        .background(Capsule().fill(Theme.accentFill))
    }

    private func tagRow(_ name: String, count: Int) -> some View {
        let onVideo = current.map { tags.tags(of: $0, camera: camera).contains(name) } ?? false
        return HStack(spacing: Space.s) {
            Button {
                state.filter = name
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "tag").foregroundStyle(Theme.accent)
                    Text(name).lineLimit(1)
                    Spacer(minLength: Space.s)
                    Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Ver os vídeos com esta tag")
            if let current {
                // Tag que o vídeo já tem: marca também o instante da janelinha.
                if onVideo, let second = state.second, let instantText {
                    let marked = tags.moments(in: [current], camera: camera).contains { $0.tag == name && $0.second == second }
                    let help = String(localized: "Marcar \(name) às \(instantText)")
                    Button {
                        tags.add(name, to: current, camera: camera, at: second)
                    } label: {
                        Image(systemName: "mappin")
                            .foregroundStyle(marked ? Theme.accent : .secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(marked)
                    .help(help)
                    .accessibilityLabel(help)
                }
                Button {
                    if onVideo {
                        tags.remove(name, from: current, camera: camera)
                    } else {
                        tags.add(name, to: current, camera: camera, at: state.second)
                    }
                } label: {
                    Image(systemName: onVideo ? "checkmark.circle.fill" : "plus.circle")
                        .foregroundStyle(onVideo ? Theme.accent : .secondary)
                }
                .buttonStyle(.plain)
                .help(onVideo ? String(localized: "Tirar a tag deste vídeo") : String(localized: "Colocar a tag neste vídeo"))
                .accessibilityLabel(onVideo ? String(localized: "Tirar a tag \(name)") : String(localized: "Colocar a tag \(name)"))
            }
        }
        .padding(.vertical, Space.xs)
        .padding(.horizontal, Space.s)
        .background(RoundedRectangle(cornerRadius: Radius.small).fill(Color.primary.opacity(0.04)))
    }

    // MARK: - Vídeos de uma tag

    private func taggedList(_ tag: String) -> some View {
        let list = tags.recordings(with: tag, camera: camera)
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) {
                Button {
                    state.filter = nil
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Voltar")
                .accessibilityLabel("Voltar")
                Label(tag, systemImage: "tag.fill").font(AppFont.heading).foregroundStyle(Theme.accent)
                Spacer()
                Text("\(list.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if list.isEmpty {
                Text("Nenhum vídeo desta câmera com esta tag.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: Space.xxs) {
                        ForEach(TagEntry.list(tag, in: list)) { entry in
                            let item = entry.item
                            Button { onOpen(item, entry.second) } label: {
                                HStack(spacing: Space.s) {
                                    Circle().fill(item.kind.color).frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(AppPreferences.shared.dayFormat.text(item.begin))
                                        if entry.second != nil {
                                            Label(String(localized: "\(item.kind.label) · às \(RecordingTimeline.clockText(entry.date))"),
                                                  systemImage: "mappin")
                                                .font(.caption).foregroundStyle(.secondary)
                                        } else {
                                            Text("\(item.kind.label) · \(timeRange(item.begin, item.end))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "play.circle").foregroundStyle(Theme.accent)
                                }
                                .padding(.vertical, Space.xs)
                                .padding(.horizontal, Space.s)
                                .background(RoundedRectangle(cornerRadius: Radius.small).fill(Color.primary.opacity(0.04)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(entry.second != nil ? String(localized: "Abrir neste ponto")
                                                      : String(localized: "Abrir este vídeo"))
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
    }

    private func timeRange(_ begin: Date, _ end: Date) -> String {
        "\(begin.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))"
    }
}
