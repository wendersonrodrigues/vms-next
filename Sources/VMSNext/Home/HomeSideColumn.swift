import SwiftUI

/// Coluna da direita: alertas de hoje, armazenamento e conexão dos equipamentos.
struct HomeSideColumn: View {
    let events: [AlarmEvent]
    let devices: [DeviceMonitor.Device]
    let checking: Bool
    let onOpenLive: (SidebarItem) -> Void
    let onSettings: (Camera, Bool) -> Void
    let onCheck: () -> Void

    @EnvironmentObject private var store: CameraStore
    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(spacing: Space.xl) {
            HomeSection(title: "Alertas de hoje") {} content: {
                TimelineView(.everyMinute) { context in today(now: context.date) }
            }
            HomeSection(title: "Armazenamento") {} content: { storage }
            HomeSection(title: "Conexão dos equipamentos") {} content: { connections }
        }
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedCard(radius: Radius.control)
    }

    // MARK: - Alertas de hoje

    private func today(now: Date) -> some View {
        let today = HomeRules.today(events, now: now, calendar: calendar)
        return panel {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("\(today.total)").font(.system(size: 34, weight: .semibold)).monospacedDigit()
                Group {
                    if let last = today.last {
                        let name = store.cameras.first { $0.id == last.cameraID }?.displayName ?? last.cameraName
                        Text("último às \(HomeRules.when(last.date, now: now, calendar: calendar)), \(name)")
                    } else {
                        Text("Nenhum alerta hoje")
                    }
                }
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
            .padding(.vertical, Space.xs)
            ForEach(today.byKind, id: \.0) { kind, count in
                Divider()
                HStack {
                    Text(kind.label)
                    Spacer()
                    Text("\(count)").bold().monospacedDigit()
                }
                .padding(.vertical, Space.xs)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - Armazenamento

    /// Um item por disco: de onde é (HD do NVR ou cartão da câmera) e o que acontece quando enche,
    /// para um disco cheio não assustar quando a gravação é cíclica.
    private var storage: some View {
        let disks = devices.filter { $0.totalMB > 0 }
        // Todos cíclicos: uma frase só embaixo vale por todos.
        let allCyclic = !disks.isEmpty && disks.allSatisfy { $0.overwrite == true }
        return panel {
            if disks.isEmpty {
                Text(checking ? String(localized: "Verificando…") : String(localized: "Nenhum disco ou cartão encontrado."))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, Space.s)
            }
            ForEach(disks) { device in
                if device.id != disks.first?.id { Divider() }
                disk(device, note: !allCyclic)
            }
            if allCyclic {
                Text("Cheio é normal: a gravação é cíclica, apaga o mais antigo e continua.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, Space.s)
            }
        }
    }

    private func disk(_ device: DeviceMonitor.Device, note: Bool) -> some View {
        let used = Double(device.totalMB - device.freeMB) / Double(device.totalMB)
        let warns = HomeRules.diskWarns(overwrite: device.overwrite, used: used)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Label(device.isRecorder ? String(localized: "\(device.name) · HD do NVR") : String(localized: "\(device.name) · cartão da câmera"),
                  systemImage: device.isRecorder ? "server.rack" : "sdcard")
                .font(AppFont.body.weight(.medium))
                .lineLimit(1)
            Text("\(HomeRules.size(device.totalMB - device.freeMB)) de \(HomeRules.size(device.totalMB))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Capsule()
                .fill(Color.primary.opacity(0.1))
                .overlay(alignment: .leading) {
                    GeometryReader { bar in
                        Capsule().fill(warns ? Theme.warning : Theme.accent)
                            .frame(width: bar.size.width * min(max(used, 0), 1))
                    }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            if note {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    if warns { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true) }
                    Text(HomeRules.diskNote(overwrite: device.overwrite, used: used, freeMB: device.freeMB))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
                .foregroundStyle(warns ? Theme.warning : .secondary)
            }
        }
        .padding(.vertical, Space.s)
    }

    // MARK: - Equipamentos

    private var connections: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            panel {
                ForEach(devices) { device in
                    if device.id != devices.first?.id { Divider() }
                    row(device)
                }
            }
            Button(action: onCheck) {
                Label("Verificar de novo", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(checking)
        }
    }

    private func row(_ device: DeviceMonitor.Device) -> some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(device.name).font(AppFont.body.weight(.medium)).lineLimit(1)
                HStack(spacing: Space.xs) {
                    Circle().fill(color(device.online)).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(HomeRules.deviceStatus(online: device.online, totalMB: device.totalMB,
                                                freeMB: device.freeMB, error: device.error))
                        .lineLimit(2)
                }
                Text(address(device)).lineLimit(1).truncationMode(.middle)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(device.error ?? "")
            Button {
                onOpenLive(device.isRecorder ? .group(device.name) : .camera(device.camera.id))
            } label: {
                Image(systemName: "video.fill").frame(width: 28, height: 28)
            }
            .help("Ver ao vivo")
            .accessibilityLabel("Ver ao vivo")
            Button {
                onSettings(device.camera, device.isRecorder)
            } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 28, height: 28)
            }
            .help("Configurações")
            .accessibilityLabel("Configurações")
        }
        .buttonStyle(.hover)
        .padding(.vertical, Space.s)
    }

    private func address(_ device: DeviceMonitor.Device) -> String {
        guard device.isRecorder else { return device.address }
        return device.channels == 1 ? String(localized: "\(device.address) · 1 canal")
            : String(localized: "\(device.address) · \(device.channels) canais")
    }

    private func color(_ online: Bool?) -> Color {
        switch online {
        case .some(true): return .green
        case .some(false): return .red
        case .none: return .gray
        }
    }
}
