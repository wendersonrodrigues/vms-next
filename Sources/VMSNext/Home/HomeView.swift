import SwiftUI

/// Tela Início: a faixa do dia, as câmeras agora, os últimos alertas e, ao lado, a situação de tudo.
struct HomeView: View {
    /// Abre o equipamento ao vivo (câmera ou NVR inteiro).
    let onOpenLive: (SidebarItem) -> Void
    /// Abre a gravação da câmera no momento do alerta.
    let onOpenRecording: (Camera.ID, Date) -> Void
    /// Abre Eventos num alerta; nil = todas as câmeras.
    let onOpenEvents: (AlarmEvent.ID?) -> Void
    /// Abre as configurações do equipamento (true = NVR inteiro).
    let onSettings: (Camera, Bool) -> Void

    @EnvironmentObject private var store: CameraStore
    @ObservedObject private var alarms = AlarmCenter.shared
    @ObservedObject private var monitor = DeviceMonitor.shared
    @StateObject private var model = HomeModel()
    @StateObject private var activity = HomeActivity()

    /// Sem `@ObservedObject`: só a grade de câmeras redesenha quando chega uma imagem.
    private var thumbnails: HomeThumbnails { .shared }

    var body: some View {
        GeometryReader { geometry in
            let side = HomeRules.sideWidth(for: geometry.size.width)
            ScrollView {
                VStack(spacing: Space.l) {
                    HomeBanner(model: model, online: monitor.onlineCount, total: monitor.devices.count,
                               checking: monitor.checking || monitor.devices.allSatisfy { $0.online == nil })
                    if let side {
                        HStack(alignment: .top, spacing: side < 320 ? Space.l : Space.xl) {
                            main
                            column.frame(width: side)
                        }
                    } else {
                        VStack(spacing: Space.xl) {
                            main
                            column
                        }
                    }
                }
                .frame(maxWidth: 1340)
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.background)
        .background(WindowVisibilityWatcher { activity.window($0) })
        .navigationTitle("Início")
        .task { await model.loadWeather() }
        .onAppear {
            ThumbnailGrabber.shared.store = store
            thumbnails.update(cameras: store.cameras)
            thumbnails.passwords(revision: store.passwordRevision)
            activity.screen(true)
        }
        .onDisappear { activity.screen(false) }
        .onChange(of: store.cameras) { _, cameras in thumbnails.update(cameras: cameras) }
        .onChange(of: store.passwordRevision) { _, revision in thumbnails.passwords(revision: revision) }
    }

    private var main: some View {
        VStack(spacing: Space.xl) {
            HomeCameras(onOpenLive: onOpenLive)
            HomeAlerts(events: HomeRules.recent(alarms.events), onOpenLive: onOpenLive,
                       onOpenRecording: onOpenRecording, onOpenEvents: onOpenEvents)
        }
        .frame(maxWidth: .infinity)
    }

    private var column: some View {
        HomeSideColumn(events: alarms.events, devices: monitor.devices, checking: monitor.checking,
                       onOpenLive: onOpenLive, onSettings: onSettings) {
            thumbnails.retryRefused()
            Task { await monitor.refresh(cameras: store.cameras) }
        }
    }
}

/// Parte do Início: título, o que vai ao lado dele e, embaixo, o conteúdo.
struct HomeSection<Accessory: View, Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                accessory
            }
            .frame(minHeight: 28)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
