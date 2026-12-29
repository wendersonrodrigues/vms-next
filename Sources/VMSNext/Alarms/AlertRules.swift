import Foundation

/// O que aparece na lista de Eventos.
struct AlertFilter: Equatable {
    /// Câmeras escolhidas; nil = todas.
    var cameras: Set<Camera.ID>?
    var severity: AlarmSeverity?
    var hideFalse = false
    var withNotes = false

    /// Câmeras cujos alertas aparecem quando `item` está escolhido; nil = todas. A câmera e o canal de NVR ligado a
    /// ela contam como uma só, e uma lente vale pela câmera inteira. Um NVR inclui as avulsas ligadas aos canais.
    static func cameras(for item: SidebarItem?, in cameras: [Camera]) -> Set<Camera.ID>? {
        /// Avulsa ligada a um canal de NVR, se ela ainda existe.
        func linked(_ channel: Camera) -> Camera.ID? {
            guard channel.group != nil, let id = channel.sameAs, cameras.contains(where: { $0.id == id }) else { return nil }
            return id
        }
        switch item {
        case nil, .all:
            return nil
        case let .group(name):
            let channels = cameras.filter { $0.group == name }
            return Set(channels.map(\.id) + channels.compactMap(linked))
        case let .camera(id), let .part(id, _):
            // Câmera que não existe mais: só o id dela (nil mostraria todas).
            guard let camera = cameras.first(where: { $0.id == id }) else { return [id] }
            let physical = linked(camera) ?? id
            let channels = cameras.filter { $0.group != nil && $0.sameAs == physical }
            return Set([id, physical] + channels.map(\.id))
        }
    }

    /// Só o início de cada alerta (o fim fica como duração), na ordem recebida.
    func apply(to events: [AlarmEvent]) -> [AlarmEvent] {
        events.filter { event in
            event.isStart
                && (cameras.map { set in event.cameraID.map(set.contains) ?? false } ?? true)
                && (severity == nil || event.severity == severity)
                && !(hideFalse && event.probablyFalse)
                && (!withNotes || event.note != nil)
        }
    }
}

/// Alertas de um período de hoje ou de um dia anterior.
struct AlertGroup: Identifiable {
    /// Começo do período ou do dia.
    let id: Date
    let title: String
    let events: [AlarmEvent]
}

/// Contas da tela de Eventos, sem interface.
enum AlertRules {
    /// Hoje, por período; antes, um grupo por dia. Os grupos saem na ordem do primeiro alerta de cada um.
    static func groups(_ events: [AlarmEvent], now: Date, calendar: Calendar) -> [AlertGroup] {
        var sections: [(id: Date, title: String, events: [AlarmEvent])] = []
        var indexes: [Date: Int] = [:]
        var range: Range<Date>?
        var current = 0
        for event in events {
            // A lista pode ter 30 mil itens: os limites só são calculados quando o alerta sai do grupo atual.
            if range?.contains(event.date) != true {
                let section = section(of: event.date, now: now, calendar: calendar)
                range = section.range
                if let index = indexes[section.range.lowerBound] {
                    current = index
                } else {
                    current = sections.count
                    indexes[section.range.lowerBound] = current
                    sections.append((section.range.lowerBound, section.title, []))
                }
            }
            sections[current].events.append(event)
        }
        return sections.map { AlertGroup(id: $0.id, title: $0.title, events: $0.events) }
    }

    private static func section(of date: Date, now: Date, calendar: Calendar) -> (range: Range<Date>, title: String) {
        let day = calendar.startOfDay(for: date)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: day)!
        let today = calendar.startOfDay(for: now)
        if day == today {
            let period = calendar.component(.hour, from: date) / 6
            let start = calendar.date(bySettingHour: period * 6, minute: 0, second: 0, of: day)!
            let end = period == 3 ? nextDay : calendar.date(bySettingHour: (period + 1) * 6, minute: 0, second: 0, of: day)!
            let title = switch period {
            case 0: String(localized: "Hoje de madrugada")
            case 1: String(localized: "Hoje de manhã")
            case 2: String(localized: "Hoje à tarde")
            default: String(localized: "Hoje à noite")
            }
            return (start..<end, title)
        }
        if day == calendar.date(byAdding: .day, value: -1, to: today) {
            return (day..<nextDay, String(localized: "Ontem"))
        }
        let style = Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar, timeZone: calendar.timeZone,
                                     capitalizationContext: .beginningOfSentence)
        return (day..<nextDay, date.formatted(style))
    }

    /// O atual, se ainda está na lista; senão o primeiro; nil com a lista vazia.
    static func selection(current: AlarmEvent.ID?, in visible: [AlarmEvent]) -> AlarmEvent.ID? {
        if let current, visible.contains(where: { $0.id == current }) { return current }
        return visible.first?.id
    }

    /// Anda `delta` linhas, parando nas pontas; sem alerta atual, vai para o primeiro.
    static func step(_ delta: Int, from id: AlarmEvent.ID?, in visible: [AlarmEvent]) -> AlarmEvent.ID? {
        guard let index = visible.firstIndex(where: { $0.id == id }) else { return visible.first?.id }
        return visible[min(max(index + delta, 0), visible.count - 1)].id
    }

    /// O alerta pedido fica fora do filtro ou da câmera escolhida?
    static func hides(_ id: AlarmEvent.ID, events: [AlarmEvent], filter: AlertFilter) -> Bool {
        guard let event = events.first(where: { $0.id == id }) else { return false }
        return filter.apply(to: [event]).isEmpty
    }

    /// Janela estreita: o painel do alerta vai para baixo da lista.
    static func isStacked(width: CGFloat) -> Bool { width < 620 }

    /// Lado a lado: o painel tem 1,15 vez a largura da lista, nunca menor que 300 pt. 1 pt é do divisor.
    static func splitWidths(_ width: CGFloat) -> (list: CGFloat, detail: CGFloat) {
        let list = max(300, ((width - 1) / 2.15).rounded())
        return (list, max(width - 1 - list, 0))
    }

    /// O que o campo "Equipamento" do registro do app pode trazer para as câmeras `ids` (ver `AlertFilter.cameras`);
    /// nil = todas. Algumas linhas guardam o endereço no lugar do nome. O endereço de um canal é o do NVR inteiro:
    /// só entra, com o nome do NVR, quando todos os canais dele estão em `ids`.
    static func logDevices(_ ids: Set<Camera.ID>?, in cameras: [Camera]) -> Set<String>? {
        guard let ids else { return nil }
        var devices = Set<String>()
        for camera in cameras where ids.contains(camera.id) {
            devices.insert(camera.displayName)
            if camera.group == nil { devices.insert(camera.host) }
        }
        for (recorder, channels) in Dictionary(grouping: cameras, by: \.group) {
            guard let recorder, channels.allSatisfy({ ids.contains($0.id) }) else { continue }
            devices.insert(recorder)
            devices.formUnion(channels.map(\.host))
        }
        return devices
    }

    /// Equipamento a marcar no registro do dispositivo: a própria câmera avulsa (ou a da lente); para um canal ou um
    /// NVR, o primeiro canal dele, que é o item do NVR no seletor. nil sem câmera escolhida.
    static func logDevice(for item: SidebarItem?, in cameras: [Camera]) -> Camera.ID? {
        let recorder: String
        switch item {
        case nil, .all:
            return nil
        case let .group(name):
            recorder = name
        case let .camera(id), let .part(id, _):
            guard let camera = cameras.first(where: { $0.id == id }) else { return nil }
            guard let group = camera.group else { return id }
            recorder = group
        }
        return cameras.first { $0.group == recorder }?.id
    }

    /// Posições de itens lado a lado, passando para a linha de baixo quando não cabem; cada um centrado na linha.
    static func flow(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var row: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var widest: CGFloat = 0
        func closeRow() {
            let height = row.map(\.height).max() ?? 0
            for size in row {
                origins.append(CGPoint(x: x, y: y + (height - size.height) / 2))
                x += size.width + spacing
            }
            widest = max(widest, x - spacing)
            y += height + spacing
            row = []
            x = 0
        }
        var used: CGFloat = 0
        for size in sizes {
            if !row.isEmpty, used + spacing + size.width > width + 0.5 {
                closeRow()
                used = 0
            }
            used += (row.isEmpty ? 0 : spacing) + size.width
            row.append(size)
        }
        if !row.isEmpty { closeRow() }
        return (origins, CGSize(width: widest, height: max(y - spacing, 0)))
    }
}
