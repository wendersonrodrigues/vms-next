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
    /// Largura máxima do conteúdo de uma seção.
    static let content: CGFloat = 720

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
                        .formStyle(.grouped)
                        // Cada seção começa do alto.
                        .id(section)
                }
                .frame(maxWidth: PreferencesLayout.content)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .navigationTitle("Preferências")
    }

    private var sections: some View {
        List(selection: Binding<PreferencesSection?>(get: { section }, set: { if let new = $0 { section = new } })) {
            ForEach(PreferencesSection.allCases) { item in
                Label {
                    Text(item.title)
                } icon: {
                    Image(systemName: item.symbol).foregroundStyle(.secondary)
                }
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
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text("Vale para o VMS Next neste Mac. As configurações de cada câmera abrem pelo botão ao lado do nome dela, na lista.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.l)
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
            Picker(selection: $language.selected) {
                ForEach(LanguageSettings.Language.allCases) { Text($0.label).tag($0) }
            } label: {
                FieldLabel(String(localized: "Idioma"), original: "Language",
                           detail: String(localized: "Idioma das telas do VMS Next."))
            }
            Picker(selection: $prefs.dayFormat) {
                // O próprio dia de hoje escrito em cada formato.
                ForEach(DayFormat.allCases) { Text($0.text(Date())).tag($0) }
            } label: {
                FieldLabel(String(localized: "Formato da data"),
                           detail: String(localized: "Como as datas aparecem nas Gravações, nos Arquivos, nas tags e nos alertas."))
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
                      detail: String(localized: "Gravações baixadas em MP4."), url: prefs.downloadFolder) { prefs.downloadFolder = $0 }
            Toggle(isOn: $prefs.askWhereToSave) {
                FieldLabel(String(localized: "Perguntar onde salvar cada arquivo"),
                           detail: String(localized: "Desligado, as fotos e os downloads vão direto para as pastas acima."))
            }
            Stepper(value: $prefs.playbackCacheGB, in: 1 ... 50) {
                FieldLabel(String(localized: "Vídeos assistidos: \(prefs.playbackCacheGB) GB"),
                           detail: String(localized: "O que você assiste fica guardado até a próxima abertura do app, para não buscar de novo no equipamento."))
            }
            // O tamanho em uso é contado de novo quando "Vídeos assistidos" aparece.
            .onAppear { cache.refresh() }
            LabeledContent {
                Button("Limpar agora") { cache.clearNow() }
                    .disabled(cache.usedMB == 0)
            } label: {
                FieldLabel(String(localized: "Em uso: \(cacheSize)"))
            }
        }
    }

    @ViewBuilder private var recordingPage: some View {
        Section {
            folderRow(String(localized: "Pasta das gravações no Mac"), original: "Caminho de gravação",
                      detail: String(localized: "Uma subpasta por câmera, com arquivos MP4."), url: prefs.recordingFolder) { prefs.recordingFolder = $0 }
            LabeledContent {
                HStack {
                    TextField("", value: $prefs.recordReserveMB, format: .number.grouping(.never))
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                    Text("MB").foregroundStyle(.secondary)
                }
            } label: {
                FieldLabel(String(localized: "Espaço que fica sempre livre no Mac"), original: "Reserva de espaço em disco",
                           detail: String(localized: "Mínimo 5000 MB. Quando chegar nele, a gravação para ou apaga as mais antigas."))
            }
            Stepper(value: $prefs.recordFileMinutes, in: 5 ... 120, step: 5) {
                FieldLabel(String(localized: "Tamanho de cada arquivo: \(prefs.recordFileMinutes) minutos"), original: "Tamanho do arquivo")
            }
            Picker(selection: $prefs.recordOverwrite) {
                Text("Parar a gravação").tag(false)
                Text("Apagar as mais antigas (cíclica)").tag(true)
            } label: {
                FieldLabel(String(localized: "Quando o espaço acabar"), original: "Espaço de armazenamento está cheio")
            }
            Toggle(isOn: $prefs.autoRecord) {
                FieldLabel(String(localized: "Gravar automaticamente"), original: "Habilitar grav",
                           detail: String(localized: "Com o VMS Next aberto, grava no Mac dentro do horário abaixo. O botão Gravar da câmera grava na hora, a qualquer momento."))
            }
            if prefs.autoRecord {
                HStack {
                    DatePicker("Das", selection: minutes($prefs.autoRecordFrom), displayedComponents: .hourAndMinute)
                    DatePicker(String(localized: "às"), selection: minutes($prefs.autoRecordTo), displayedComponents: .hourAndMinute)
                }
                Toggle("Todas as câmeras", isOn: $prefs.autoRecordAll)
                if !prefs.autoRecordAll {
                    ForEach(store.cameras) { camera in
                        Toggle(camera.displayName, isOn: Binding(
                            get: { prefs.autoRecordCameras.contains(camera.id) },
                            set: { on in if on { prefs.autoRecordCameras.insert(camera.id) } else { prefs.autoRecordCameras.remove(camera.id) } }
                        ))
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
            Toggle(isOn: $prefs.restoreState) {
                FieldLabel(String(localized: "Voltar para onde parei"), original: "Retomar ao estado anterior",
                           detail: String(localized: "Guarda a câmera e o modelo de tela escolhidos. O app sempre abre no Início."))
            }
            Toggle(isOn: Binding(get: { vault.hasRememberedLogin }, set: { try? vault.setRemember($0); vault.objectWillChange.send() })) {
                FieldLabel(String(localized: "Lembrar login e senha"), original: "Lembrar login e senha",
                           detail: String(localized: "Entra direto, sem pedir a senha do VMS Next. Desligado, pede a senha toda vez."))
            }
            Toggle(isOn: $prefs.syncDeviceClock) {
                FieldLabel(String(localized: "Acertar o relógio das câmeras com o do Mac"), original: "Sincronizar automaticamente com o horário do sistema",
                           detail: String(localized: "Ao abrir o app, ajusta a data e a hora de cada câmera e NVR. Deixe desligado se elas já usam a internet (NTP)."))
            }
            Picker(selection: $prefs.singleQualityHD) {
                Text("HD (vídeo principal)").tag(true)
                Text("SD (vídeo extra)").tag(false)
            } label: {
                FieldLabel(String(localized: "Qualidade ao abrir uma câmera"), original: "Auto comutação entre stream secundário e principal",
                           detail: String(localized: "O mosaico usa sempre o vídeo extra, mais leve; a câmera em tela cheia começa nesta qualidade."))
            }
        }
    }

    @ViewBuilder private var snapshotPage: some View {
        Section {
            Toggle(isOn: $prefs.autoSnapshot) {
                FieldLabel(String(localized: "Tirar fotos automaticamente"), original: "Captura automática",
                           detail: String(localized: "Salva uma foto de cada câmera que está na tela, na pasta das fotos → Captura automática."))
            }
            Picker(selection: $prefs.autoSnapshotSeconds) {
                ForEach([30, 60, 300, 600, 1800, 3600], id: \.self) { seconds in
                    Text(seconds < 60 ? "\(seconds) segundos" : seconds < 3600 ? "\(seconds / 60) minuto(s)" : "1 hora").tag(seconds)
                }
            } label: {
                FieldLabel(String(localized: "A cada"))
            }
            .disabled(!prefs.autoSnapshot)
        }
    }

    @ViewBuilder private var alertsPage: some View {
        Section {
            Picker(selection: $prefs.maxEvents) {
                ForEach([100, 500, 1000, 5000, 30000], id: \.self) { Text("\($0)").tag($0) }
            } label: {
                FieldLabel(String(localized: "Quantos alertas guardar na lista"), original: "Informação de número de alarme",
                           detail: String(localized: "Os mais antigos saem da lista de Eventos quando passar deste número. A lista fica guardada no Mac."))
            }
            Picker(selection: $prefs.logDays) {
                ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) dias").tag($0) }
            } label: {
                FieldLabel(String(localized: "Guardar o registro do app por"), original: "Tempo de log salvo",
                           detail: String(localized: "Entradas, configurações alteradas, reinícios, fotos e downloads (Eventos → Registro)."))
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
            Toggle(isOn: $alarms.enabled) {
                FieldLabel(String(localized: "Receber alertas das câmeras"), detail: String(localized: "Notificações do macOS quando uma câmera detecta algo."))
            }
            Toggle(isOn: Binding(get: { background.launchAtLogin }, set: { background.setLaunchAtLogin($0) })) {
                FieldLabel(String(localized: "Abrir junto com o Mac"), detail: String(localized: "O app fica na barra de menus recebendo alertas."))
            }
            Toggle(isOn: $background.hideDockWhenClosed) {
                FieldLabel(String(localized: "Esconder do Dock com a janela fechada"), detail: String(localized: "Continua acessível pelo ícone na barra de menus."))
            }
            if let error = background.loginError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
        }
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
