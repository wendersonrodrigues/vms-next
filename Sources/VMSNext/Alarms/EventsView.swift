import SwiftUI
import UniformTypeIdentifiers

/// Histórico de alarmes e preferências de notificação.
struct EventsView: View {
    @ObservedObject var center: AlarmCenter
    /// O que está escolhido na lista de câmeras: aqui é o filtro.
    @Binding var selection: SidebarItem?
    /// Alerta pedido de fora (notificação, barra de menus); consumido ao abrir.
    @Binding var requested: AlarmEvent.ID?
    @EnvironmentObject private var store: CameraStore
    let onOpenCamera: (Camera.ID) -> Void
    /// Abre a gravação da câmera no momento do alerta.
    let onOpenRecording: (Camera.ID, Date) -> Void

    @StateObject private var state = EventsUIState()

    var body: some View {
        Group {
            if state.tab == .log {
                LogsView(cameras: filter.cameras, title: cameraName,
                         device: AlertRules.logDevice(for: selection, in: store.cameras),
                         onShowAll: { selection = .all })
            } else {
                alerts
            }
        }
        .background {
            // Em outra view que não a das folhas da foto e da nota: duas na mesma não abrem direito.
            Color.clear.sheet(isPresented: $state.showSettings) {
                AlertSettingsView(center: center).environmentObject(store).sheetControls()
            }
        }
        .toolbar {
            BarItem(placement: .principal) {
                Segments(String(localized: "Mostrar"), selection: $state.tab,
                         [Segment(EventsUIState.Tab.alerts, String(localized: "Alertas")),
                          Segment(EventsUIState.Tab.log, String(localized: "Registro"))])
                .help("Alertas das câmeras ou o registro de tudo o que aconteceu (no app e nos equipamentos)")
            }
            BarItem {
                Button {
                    state.showSettings = true
                } label: {
                    Label("Ajustes dos alertas", systemImage: "slider.horizontal.3")
                        .labelStyle(.titleAndIcon)
                }
                .help("Ajustes dos alertas: notificações, sons, alertas repetidos e mesma câmera no NVR")
            }
        }
        .navigationSubtitle(cameraName ?? String(localized: "Todas as câmeras"))
        .onAppear {
            center.markAllRead()
            openRequested()
        }
        .onChange(of: requested) { openRequested() }
        .onChange(of: center.events.count) { center.markAllRead() }
    }

    private var filter: AlertFilter {
        AlertFilter(cameras: AlertFilter.cameras(for: selection, in: store.cameras), severity: state.severity,
                    hideFalse: state.hideFalse, withNotes: state.withNotes)
    }

    /// Nome do que filtra a lista; nil com todas as câmeras.
    private var cameraName: String? {
        switch selection {
        case nil, .all: return nil
        case let .group(name): return name
        case let .camera(id), let .part(id, _):
            return store.cameras.first { $0.id == id }?.displayName ?? String(localized: "Câmera removida")
        }
    }

    private var actions: AlertActions {
        AlertActions(center: center, state: state, onLive: onOpenCamera, onPlay: onOpenRecording)
    }

    /// Abre no alerta pedido, desligando o que o esconderia. Alerta que não existe mais: a lista fica como está.
    private func openRequested() {
        guard let id = requested else { return }
        requested = nil
        state.tab = .alerts
        state.viewingPhoto = nil
        state.editingNote = nil
        state.showSettings = false
        guard center.events.contains(where: { $0.id == id }) else { return }
        if AlertRules.hides(id, events: center.events, filter: filter) {
            selection = .all
            state.severity = nil
            state.hideFalse = false
            state.withNotes = false
        }
        state.select(id)
        state.wantsFocus = true
    }

    /// A escolha continua enquanto estiver na lista; um alerta novo não a muda.
    private func keepSelection() {
        let next = AlertRules.selection(current: state.selected, in: filter.apply(to: center.events))
        if next != state.selected { state.selected = next }
    }

    private var alerts: some View {
        // Uma vez por desenho: a lista pode ter 30 mil alertas.
        let visible = filter.apply(to: center.events)
        let shown = AlertRules.selection(current: state.selected, in: visible)
        let index = visible.firstIndex { $0.id == shown }
        let cameras = Dictionary(store.cameras.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let actions = actions
        return VStack(spacing: 0) {
            filterBar
            Divider()
            GeometryReader { proxy in
                let stacked = AlertRules.isStacked(width: proxy.size.width)
                let widths = AlertRules.splitWidths(proxy.size.width)
                // AnyLayout: a lista não perde a rolagem nem o foco quando a janela estreita.
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    listColumn(visible: visible, shown: shown, cameras: cameras, actions: actions)
                        .frame(width: stacked ? nil : widths.list)
                    Divider()
                    Group {
                        if let index {
                            AlertDetail(visible: visible, index: index,
                                        camera: visible[index].cameraID.flatMap { cameras[$0] }, actions: actions)
                        } else {
                            ContentUnavailableView {
                                Label("Nada selecionado", systemImage: "bell")
                            } description: {
                                Text("Escolha um alerta na lista.")
                            }
                        }
                    }
                    .frame(width: stacked ? nil : widths.detail, height: stacked ? (proxy.size.height * 0.45).rounded() : nil)
                    .frame(maxWidth: .infinity, maxHeight: stacked ? nil : .infinity)
                }
            }
        }
        .onChange(of: shown, initial: true) { keepSelection() }
        .sheet(isPresented: Binding(get: { state.viewingPhoto != nil }, set: { if !$0 { state.viewingPhoto = nil } })) {
            AlarmPhotoViewer(events: visible.filter { $0.hasPhoto == true }, state: state, cameras: cameras, actions: actions)
                .sheetControls()
        }
        .background {
            // Em outra view: duas folhas na mesma não abrem direito.
            Color.clear.sheet(isPresented: Binding(get: { state.editingNote != nil },
                                                   set: { if !$0 { state.editingNote = nil } })) {
                if let event = center.events.first(where: { $0.id == state.editingNote }) {
                    AlertNoteEditor(event: event, center: center, state: state).sheetControls()
                } else {
                    Button("Fechar") { state.editingNote = nil }.padding(Space.l).sheetControls()
                }
            }
        }
        .alert("Limpar a lista de alertas?", isPresented: $state.confirmingClear) {
            Button("Limpar a lista", role: .destructive) { center.clear() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Todos os alertas, de todas as câmeras, e as fotos deles saem da lista. As gravações continuam nas câmeras e no NVR.")
        }
    }

    private func listColumn(visible: [AlarmEvent], shown: AlarmEvent.ID?, cameras: [Camera.ID: Camera],
                            actions: AlertActions) -> some View {
        VStack(spacing: 0) {
            Group {
                if center.events.isEmpty {
                    ContentUnavailableView {
                        Label("Nenhum alerta ainda", systemImage: "bell.slash")
                    } description: {
                        Text("Os alarmes das câmeras e do NVR aparecem aqui assim que acontecem.")
                    }
                    .onAppear { state.wantsFocus = false }
                } else if visible.isEmpty {
                    ContentUnavailableView {
                        Label("Nenhum alerta com esse filtro", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Troque a gravidade, a câmera ou desligue os filtros.")
                    } actions: {
                        if cameraName != nil {
                            Button("Mostrar todas as câmeras") { selection = .all }
                        }
                    }
                    .onAppear { state.wantsFocus = false }
                } else {
                    AlertList(groups: AlertRules.groups(visible, now: Date(), calendar: .current), shown: shown,
                              cameras: cameras, state: state, actions: actions)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("\(visible.count) alerta(s)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Limpar…") { state.confirmingClear = true }
                    .controlSize(.small)
                    .disabled(center.events.isEmpty)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
        }
    }

    /// Gravidade, filtros rápidos, a câmera escolhida e as sonecas valendo agora.
    private var filterBar: some View {
        FlowLayout(spacing: Space.m) {
            Segments(String(localized: "Gravidade"), selection: $state.severity,
                     [Segment(AlarmSeverity?.none, String(localized: "Todas"))]
                         + AlarmSeverity.allCases.reversed().map { Segment(Optional($0), $0.label) })
            .help("Mostrar só os alertas desta gravidade")
            Toggle("Esconder prováveis falsos alarmes", isOn: $state.hideFalse)
                .toggleStyle(.checkbox)
                .help("Movimento em que a IA não achou pessoa, veículo nem animal")
            Toggle("Com nota", isOn: $state.withNotes)
                .toggleStyle(.checkbox)
            if let cameraName {
                FilterChip.only(cameraName) { selection = .all }
            }
            ForEach(center.activeSnoozes, id: \.key) { snooze in
                let name = store.cameras.first { $0.id == snooze.cameraID }?.displayName ?? "?"
                FilterChip(icon: "moon.zzz.fill", text: Text("\(name) · \(snooze.kind?.label ?? String(localized: "todos os tipos")) · até \(snooze.until.formatted(date: .omitted, time: .shortened))"),
                           help: String(localized: "Acordar: voltar a avisar"), label: String(localized: "Acordar \(name)")) {
                    center.cancelSnooze(snooze.key)
                }
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
    }
}

final class EventsUIState: ObservableObject {
    enum Tab { case alerts, log }
    @Published var showSettings = false
    @Published var tab: Tab = .alerts
    @Published var severity: AlarmSeverity?
    @Published var hideFalse = false
    @Published var withNotes = false
    /// Alerta escolhido na lista, o do painel.
    @Published var selected: AlarmEvent.ID?
    /// Linha para a lista mostrar, rolando se preciso.
    @Published var scrollTarget: AlarmEvent.ID?
    /// Alerta com a nota aberta para editar.
    @Published var editingNote: AlarmEvent.ID?
    /// Alerta com a foto aberta em tamanho grande.
    @Published var viewingPhoto: AlarmEvent.ID?
    @Published var confirmingClear = false
    /// A lista deve pegar o foco: uma vez ao abrir Eventos e quando um alerta é pedido de fora.
    @Published var wantsFocus = true

    /// Escolhe o alerta e rola a lista até ele.
    func select(_ id: AlarmEvent.ID) {
        selected = id
        scrollTarget = id
    }
}

extension AlarmSeverity {
    var color: Color {
        switch self {
        case .low: return .secondary
        case .medium: return Theme.warning
        case .high: return .red
        }
    }
}
