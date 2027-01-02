import AppKit
import SwiftUI

/// Seções das Preferências, na ordem da coluna à esquerda.
enum PreferencesSection: String, CaseIterable, Identifiable {
    case appearance, files, recording, opening, snapshot, alerts, background

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return String(localized: "Aparência")
        case .files: return String(localized: "Arquivos")
        case .recording: return String(localized: "Gravação no Mac")
        case .opening: return String(localized: "Ao abrir o app")
        case .snapshot: return String(localized: "Captura automática")
        case .alerts: return String(localized: "Alertas")
        case .background: return String(localized: "Segundo plano")
        }
    }

    var symbol: String {
        switch self {
        case .appearance: return "sun.max"
        case .files: return "folder"
        case .recording: return "record.circle"
        case .opening: return "house"
        case .snapshot: return "camera"
        case .alerts: return "bell"
        case .background: return "moon"
        }
    }
}

/// Medidas da tela de Preferências.
enum PreferencesLayout {
    /// Coluna das seções, mais estreita com a janela pequena.
    static func sidebar(windowWidth: CGFloat) -> CGFloat { windowWidth < 760 ? 180 : 220 }
}

/// Preferências do app: as seções à esquerda e uma de cada vez à direita.
struct PreferencesView: View {
    @Binding var section: PreferencesSection
    let onOpenEvents: () -> Void

    @ObservedObject private var appearance = AppearanceSettings.shared
    @ObservedObject private var language = LanguageSettings.shared
    @ObservedObject private var background = BackgroundSettings.shared
    @ObservedObject private var alarms = AlarmCenter.shared
    @ObservedObject private var prefs = AppPreferences.shared
    @ObservedObject private var vault = Vault.shared
    @ObservedObject private var recorder = LocalRecorder.shared
    @ObservedObject private var cache = PlaybackCache.shared
    @EnvironmentObject private var store: CameraStore

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                sections
                    // A tela divide a janela só com a coluna de telas.
                    .frame(width: PreferencesLayout.sidebar(windowWidth: geometry.size.width + NavigationRail.width))
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Form { page }
                        .pageForm()
                        // Cada seção começa do alto.
                        .id(section)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .navigationTitle("Preferências")
    }

    private var sections: some View {
        List(selection: Binding<PreferencesSection?>(get: { section }, set: { if let new = $0 { section = new } })) {
            ForEach(PreferencesSection.allCases) { item in
                MenuRow(title: item.title, icon: item.symbol)
                .tag(item)
                .rowSelection(item == section)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(section.title)
                .font(AppFont.title)
                .accessibilityAddTraits(.isHeader)
            Text("Vale para o VMS Next neste Mac. As configurações de cada câmera abrem pelo botão ao lado do nome dela, na lista.")
                .font(AppFont.body).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pageColumn()
    }

    @ViewBuilder private var page: some View {
        switch section {
        case .appearance: appearancePage
        case .files: filesPage
        case .recording: recordingPage
        case .opening: openingPage
        case .snapshot: snapshotPage
        case .alerts: alertsPage
        case .background: backgroundPage
        }
    }

    @ViewBuilder private var appearancePage: some View {
        Section {
            LabeledContent {
                Segments(String(localized: "Tema"), selection: $appearance.mode,
                         AppearanceSettings.Mode.allCases.map { Segment($0, $0.label) })
            } label: {
                FieldLabel(String(localized: "Tema"), detail: String(localized: "Escuro deixa o mosaico mais confortável à noite. \"Igual ao Mac\" segue os Ajustes do Sistema."))
            }
            FieldPair {
                CompactPicker(String(localized: "Idioma"), selection: $language.selected,
                              detail: String(localized: "Idioma das telas do VMS Next.")) {
                    ForEach(LanguageSettings.Language.allCases) { Text($0.label).tag($0) }
                }
            } second: {
                CompactPicker(String(localized: "Formato da data"), selection: $prefs.dayFormat,
                              detail: String(localized: "Como as datas aparecem nas Gravações, nos Arquivos, nas tags e nos alertas.")) {
                    // O próprio dia de hoje escrito em cada formato.
                    ForEach(DayFormat.allCases) { Text($0.text(Date())).tag($0) }
                }
            }
            if language.needsRestart {
                HStack {
                    Label("O idioma muda depois de reiniciar o VMS Next.", systemImage: "arrow.clockwise")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reiniciar agora") { language.restart() }
                        .buttonStyle(.appProminent)
                }
            }
        }
    }

    @ViewBuilder private var filesPage: some View {
        Section {
            folderRow(String(localized: "Pasta das fotos"), original: "Caminho de foto",
                      detail: String(localized: "Fotos do quadro (ao vivo e gravações) e a captura automática."),
                      url: prefs.photoFolder) { prefs.photoFolder = $0 }
            folderRow(String(localized: "Pasta dos downloads"), original: "Baixar caminho",
                      detail: String(localized: "Gravações baixadas. O formato fica no menu ⋯ das Gravações."), url: prefs.downloadFolder) { prefs.downloadFolder = $0 }
            CompactToggle(String(localized: "Perguntar onde salvar cada arquivo"), isOn: $prefs.askWhereToSave,
                          detail: String(localized: "Desligado, as fotos e os downloads vão direto para as pastas acima."))
            FieldPair {
                // Diminuir o limite apaga vídeos: só vale ao sair da caixa.
                NumberBox(String(localized: "Vídeos assistidos"), value: $prefs.playbackCacheGB, in: 1 ... 50, unit: "GB",
                          detail: String(localized: "O que você assiste fica guardado até a próxima abertura do app, para não buscar de novo no equipamento."),
                          whenDone: true)
                    // O tamanho em uso é contado de novo quando "Vídeos assistidos" aparece.
                    .onAppear { cache.refresh() }
            } second: {
                HStack(spacing: Space.s) {
                    FieldLabel(String(localized: "Em uso: \(cacheSize)"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Limpar agora") { cache.clearNow() }
                        .controlSize(.small)
                        .disabled(cache.usedMB == 0)
                }
                .compactRow()
            }
        }
    }

    @ViewBuilder private var recordingPage: some View {
        Section {
            folderRow(String(localized: "Pasta das gravações no Mac"), original: "Caminho de gravação",
                      detail: String(localized: "Uma subpasta por câmera, com arquivos MP4."), url: prefs.recordingFolder) { prefs.recordingFolder = $0 }
            // Valem na hora (não há Salvar): as caixas só gravam ao sair.
            NumberBox(String(localized: "Espaço que fica sempre livre no Mac"), value: $prefs.recordReserveMB, in: 5000 ... 9_999_999,
                      unit: "MB", detail: String(localized: "Quando chegar nele, a gravação para ou apaga as mais antigas."),
                      pinned: true, whenDone: true)
            NumberBox(String(localized: "Tamanho de cada arquivo"), value: $prefs.recordFileMinutes, in: 5 ... 120, unit: "min",
                      whenDone: true)
            CompactPicker(String(localized: "Quando o espaço acabar"), selection: $prefs.recordOverwrite) {
                Text("Parar a gravação").tag(false)
                Text("Apagar as mais antigas (cíclica)").tag(true)
            }
            CompactToggle(String(localized: "Gravar automaticamente"), isOn: $prefs.autoRecord,
                          detail: String(localized: "Com o VMS Next aberto, grava no Mac dentro do horário abaixo. O botão Gravar da câmera grava na hora, a qualquer momento."))
            if prefs.autoRecord {
                FieldPair {
                    timeRow(String(localized: "Das"), $prefs.autoRecordFrom)
                } second: {
                    timeRow(String(localized: "às"), $prefs.autoRecordTo)
                }
                CompactToggle(String(localized: "Todas as câmeras"), isOn: $prefs.autoRecordAll)
                if !prefs.autoRecordAll {
                    FieldPairs(store.cameras.map(\.id)) { id in
                        if let camera = store.cameras.first(where: { $0.id == id }) {
                            CompactToggle(camera.displayName, isOn: Binding(
                                get: { prefs.autoRecordCameras.contains(id) },
                                set: { on in if on { prefs.autoRecordCameras.insert(id) } else { prefs.autoRecordCameras.remove(id) } }
                            ))
                        }
                    }
                }
            }
            if let error = recorder.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
        }
    }

    @ViewBuilder private var openingPage: some View {
        Section {
            FieldPair {
                CompactToggle(String(localized: "Voltar para onde parei"), isOn: $prefs.restoreState,
                              detail: String(localized: "Guarda a câmera e o modelo de tela escolhidos. O app sempre abre no Início."))
            } second: {
                CompactToggle(String(localized: "Lembrar login e senha"),
                              isOn: Binding(get: { vault.hasRememberedLogin }, set: { try? vault.setRemember($0); vault.objectWillChange.send() }),
                              detail: String(localized: "Entra direto, sem pedir a senha do VMS Next. Desligado, pede a senha toda vez."))
            }
            CompactToggle(String(localized: "Acertar o relógio das câmeras com o do Mac"), isOn: $prefs.syncDeviceClock,
                          detail: String(localized: "Ao abrir o app, ajusta a data e a hora de cada câmera e NVR. Deixe desligado se elas já usam a internet (NTP)."))
            CompactPicker(String(localized: "Qualidade ao abrir uma câmera"), selection: $prefs.singleQualityHD,
                          detail: String(localized: "O mosaico usa sempre o vídeo extra, mais leve; a câmera em tela cheia começa nesta qualidade.")) {
                Text("HD (vídeo principal)").tag(true)
                Text("SD (vídeo extra)").tag(false)
            }
        }
    }

    @ViewBuilder private var snapshotPage: some View {
        Section {
            FieldPair {
                CompactToggle(String(localized: "Tirar fotos automaticamente"), isOn: $prefs.autoSnapshot,
                              detail: String(localized: "Salva uma foto de cada câmera que está na tela, na pasta das fotos → Captura automática."))
            } second: {
                CompactPicker(String(localized: "A cada"), selection: $prefs.autoSnapshotSeconds) {
                    ForEach([30, 60, 300, 600, 1800, 3600], id: \.self) { seconds in
                        Text(seconds < 60 ? "\(seconds) segundos" : seconds < 3600 ? "\(seconds / 60) minuto(s)" : "1 hora").tag(seconds)
                    }
                }
                .disabled(!prefs.autoSnapshot)
            }
        }
    }

    @ViewBuilder private var alertsPage: some View {
        Section {
            FieldPair {
                CompactPicker(String(localized: "Quantos alertas guardar na lista"), selection: $prefs.maxEvents,
                              detail: String(localized: "Os mais antigos saem da lista de Eventos quando passar deste número. A lista fica guardada no Mac.")) {
                    ForEach([100, 500, 1000, 5000, 30000], id: \.self) { Text("\($0)").tag($0) }
                }
            } second: {
                CompactPicker(String(localized: "Guardar o registro do app por"), selection: $prefs.logDays,
                              detail: String(localized: "Entradas, configurações alteradas, reinícios, fotos e downloads (Eventos → Registro).")) {
                    ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) dias").tag($0) }
                }
            }
        } footer: {
            HStack(spacing: Space.s) {
                Text("Notificações, sons e a IA ficam em Eventos → Ajustes dos alertas.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Abrir Eventos", action: onOpenEvents)
            }
        }
    }

    @ViewBuilder private var backgroundPage: some View {
        Section {
            FieldPair {
                CompactToggle(String(localized: "Receber alertas das câmeras"), isOn: $alarms.enabled,
                              detail: String(localized: "Notificações do macOS quando uma câmera detecta algo."))
            } second: {
                CompactToggle(String(localized: "Abrir junto com o Mac"),
                              isOn: Binding(get: { background.launchAtLogin }, set: { background.setLaunchAtLogin($0) }),
                              detail: String(localized: "O app fica na barra de menus recebendo alertas."))
            }
            CompactToggle(String(localized: "Esconder do Dock com a janela fechada"), isOn: $background.hideDockWhenClosed,
                          detail: String(localized: "Continua acessível pelo ícone na barra de menus."))
            if let error = background.loginError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
        }
    }

    /// Nome à esquerda e a hora à direita, como nas outras peças.
    private func timeRow(_ title: String, _ value: Binding<Int>) -> some View {
        HStack(spacing: Space.s) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            DatePicker(title, selection: minutes(value), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.field)
        }
        .compactRow()
    }

    /// Tamanho do que está guardado: MB abaixo de 1 GB, GB com uma casa acima disso.
    private var cacheSize: String {
        cache.usedMB < 1024 ? "\(cache.usedMB) MB"
            : "\((Double(cache.usedMB) / 1024).formatted(.number.precision(.fractionLength(1)))) GB"
    }

    /// Minutos desde a meia-noite como Date (para o seletor de hora).
    private func minutes(_ value: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(value.wrappedValue * 60)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                value.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }

    private func folderRow(_ title: String, original: String, detail: String, url: URL, set: @escaping (URL) -> Void) -> some View {
        LabeledContent {
            HStack {
                Text(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Button("Escolher…") { if let new = prefs.chooseFolder(current: url) { set(new) } }
                Button {
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "folder")
                }
                .help("Abrir a pasta no Finder")
                .accessibilityLabel("Abrir a pasta no Finder")
            }
        } label: {
            FieldLabel(title, original: original, detail: detail)
        }
    }
}
