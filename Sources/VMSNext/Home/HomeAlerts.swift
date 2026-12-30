import SwiftUI

/// "Últimos alertas": as cinco linhas mais novas, com atalhos para a gravação e o ao vivo.
struct HomeAlerts: View {
    let events: [AlarmEvent]
    let onOpenLive: (SidebarItem) -> Void
    let onOpenRecording: (Camera.ID, Date) -> Void
    let onOpenEvents: (AlarmEvent.ID?) -> Void

    @EnvironmentObject private var store: CameraStore

    var body: some View {
        HomeSection(title: "Últimos alertas") {
            Spacer(minLength: 0)
            Button("Ver eventos") { onOpenEvents(nil) }
                .controlSize(.small)
        } content: {
            VStack(spacing: 0) {
                if events.isEmpty {
                    Text("Nenhum alerta ainda")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Space.m)
                }
                ForEach(events) { event in
                    if event.id != events.first?.id { Divider() }
                    row(event)
                }
            }
            .themedCard(radius: Radius.control)
        }
    }

    private func row(_ event: AlarmEvent) -> some View {
        // Câmera que saiu da lista: sem os botões.
        let camera = store.cameras.first { $0.id == event.cameraID }
        return HStack(spacing: Space.m) {
            Button {
                onOpenEvents(event.id)
            } label: {
                HStack(spacing: Space.m) {
                    AlertThumbnail(event: event, size: CGSize(width: 80, height: 45))
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(event.title).font(AppFont.heading).lineLimit(1)
                        AlertFindings(event: event)
                        HomeAlertTime(cameraName: camera?.displayName ?? event.cameraName, date: event.date)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Abrir este alerta em Eventos")
            if let camera {
                Button {
                    onOpenRecording(camera.id, event.date)
                } label: {
                    Label("Ver gravação", systemImage: "play.fill")
                }
                Button {
                    onOpenLive(.camera(camera.id))
                } label: {
                    Label("Ao vivo", systemImage: "video.fill")
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
    }
}

/// Câmera e horário; a data entra quando o dia vira.
private struct HomeAlertTime: View {
    let cameraName: String
    let date: Date

    @Environment(\.calendar) private var calendar

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(verbatim: "\(cameraName) · \(HomeRules.when(date, now: context.date, calendar: calendar))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
