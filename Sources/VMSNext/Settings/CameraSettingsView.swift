import SwiftUI

/// Conteúdo de uma categoria de configuração para um alvo (câmera, NVR ou canal).
struct SettingsContent: View {
    let target: SettingsTarget
    let category: SettingsCategory
    private var camera: Camera { target.camera }

    @EnvironmentObject private var store: CameraStore

    /// Canais do NVR: o maior canal cadastrado (mínimo 1); o NVR informa o total exato nas telas que o leem.
    private var recorderChannels: Int {
        max(store.channels(in: camera.group ?? "").map(\.channel).max() ?? 1, 1)
    }

    var body: some View {
        switch category {
        case .imageParams:
            CameraParamsView(camera: camera)
        case .exposure:
            ConfigFormView(camera: camera, spec: ConfigFormSpecs.exposure(camera: camera))
        case .encoding:
            perChannel { ConfigFormView(camera: $0, spec: ConfigFormSpecs.encoding(camera: $0)) }
        case .volume:
            ConfigFormView(camera: camera, spec: ConfigFormSpecs.volume(camera: camera))
        case .netServices:
            ConfigFormView(camera: camera, spec: ConfigFormSpecs.networkServices(camera: camera))
        case .wifi:
            WiFiView(camera: camera)
        case .ptzSerial:
            ConfigFormView(camera: camera, spec: ConfigFormSpecs.ptzSerial(camera: camera))
        case .overlay:
            OverlayView(camera: camera)
        case .recording:
            RecordingConfigView(camera: camera)
        case .snapshot:
            PhotoConfigView(camera: camera)
        case .smartAlert:
            if target.scope == .recorder {
                RecorderChannelView(recorder: camera, channelCount: recorderChannels) { channel in
                    SmartAlertView(camera: channel)
                }
            } else {
                SmartAlertView(camera: camera)
            }
        case .vehicle:
            EventConfigView(camera: camera, screen: .vehicle, allChannels: target.scope == .recorder)
        case .face:
            EventConfigView(camera: camera, screen: .face, allChannels: target.scope == .recorder)
        case .videoLoss:
            EventConfigView(camera: camera, screen: .videoLoss, allChannels: target.scope == .recorder)
        case .blind:
            EventConfigView(camera: camera, screen: .blind, allChannels: target.scope == .recorder)
        case .abnormality:
            EventConfigView(camera: camera, screen: .abnormality)
        case .alarmOutput:
            AlarmOutputView(camera: camera)
        case .manualAlarm:
            EventConfigView(camera: camera, screen: .manualAlarm)
        case .disk:
            DiskView(camera: camera)
        case .dateTime:
            DateTimeView(camera: camera)
        case .maintenance:
            MaintenanceView(camera: camera, isRecorder: target.scope == .recorder)
        case .users:
            UsersView(camera: camera)
        case .defaults:
            RestoreDefaultsView(camera: camera)
        case .network:
            NetworkView(camera: camera)
        case .digitalChannels, .channelMode, .channelStatus:
            RecorderInfoView(camera: camera, category: category)
        case .version:
            VersionView(camera: camera)
        }
    }

    /// Só a Mídia tem o seletor de canal, como no VMS antigo: aparece em toda câmera avulsa, mesmo com um canal só
    /// (fica em "1"); na lente dupla (Quintal/Corredor) troca de canal. No NVR e nos canais dele, a tela vai direto.
    @ViewBuilder
    private func perChannel<Content: View>(@ViewBuilder _ content: @escaping (Camera) -> Content) -> some View {
        if target.scope == .camera {
            RecorderChannelView(recorder: camera, channelCount: 1, initialChannel: camera.channel, content: content)
        } else {
            content(camera)
        }
    }
}

final class SettingsPaneState: ObservableObject {
    /// Capacidades do equipamento: esconde as telas de funções que ele não tem.
    @Published var profile = DeviceCapabilities.Profile.empty
    /// Equipamento (endereço e porta) a que `profile` se refere; outro valor = ainda lendo.
    @Published var loadedFor: String?
    /// Busca de ajustes: vale ao trocar de equipamento.
    @Published var query = ""
    /// O campo de busca tem o foco (o Salvar fica sem o atalho Return).
    @Published var searching = false
}

/// Configurações embutidas na janela principal (como no VMS antigo): o alvo é o que está escolhido na
/// lista de câmeras ao lado. As categorias ficam sempre ao lado; trocar de câmera mantém a escolhida.
struct SettingsPane: View {
    let target: SettingsTarget?
    @Binding var category: SettingsCategory?
    /// Falso na janela estreita enquanto a lista de equipamentos está no lugar das categorias.
    var showsCategories = true

    @StateObject private var state = SettingsPaneState()

    private var endpoint: String? { target.map { "\($0.camera.host):\($0.camera.dvripPort)" } }
    /// nil enquanto as capacidades deste equipamento são lidas.
    private var profile: DeviceCapabilities.Profile? { state.loadedFor == endpoint ? state.profile : nil }

    var body: some View {
        Group {
            if let target, target.camera.isOnvif {
                OnvifInfoView(camera: target.camera)
            } else if let target {
                let scope = target.scope.categories
                let shown = SettingsLayout.shown(category, in: scope, profile: profile)
                HStack(spacing: 0) {
                    if showsCategories {
                        SettingsSidebar(target: target,
                                        categories: scope.filter { $0.isSupported(by: profile ?? .empty) },
                                        current: shown ?? category, state: state) { category = $0 }
                            .frame(width: SettingsLayout.sidebar)
                        Divider()
                    }
                    if let shown {
                        page(target, shown)
                    } else {
                        ProgressView(target.scope == .recorder ? LocalizedStringKey("Lendo do NVR…") : LocalizedStringKey("Lendo da câmera…"))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("Escolha um equipamento", systemImage: "gearshape.2")
                } description: {
                    Text("Clique numa câmera, num NVR ou num canal na lista ao lado para ver as configurações dele.")
                }
            }
        }
        // Sem a coluna, o campo de busca some sem avisar que perdeu o foco.
        .onChange(of: showsCategories) { state.searching = false }
        .task(id: endpoint) {
            guard let target, !target.camera.isOnvif, let endpoint else { return }
            let profile = await DeviceCapabilities.profile(for: target.camera)
            // Trocou de equipamento no meio: esta leitura não vale mais.
            guard !Task.isCancelled else { return }
            state.profile = profile
            state.loadedFor = endpoint
        }
    }

    /// Título da categoria (o ⓘ diz o que ela tem e o nome no VMS antigo) e a tela.
    private func page(_ target: SettingsTarget, _ category: SettingsCategory) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                Text(category.title).font(AppFont.title)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint(category.subtitle)
                InfoTip(text: category.subtitle)
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.l)
            .padding(.bottom, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .pageColumn()
            SettingsContent(target: target, category: category)
                .id("\(target.camera.id)-\(target.scope)-\(category)")
                .environment(\.settingsCategory, category)
                .environment(\.settingsName, target.title)
                .environment(\.settingsSearching, state.searching && showsCategories)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
