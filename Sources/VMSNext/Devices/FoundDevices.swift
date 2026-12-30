import SwiftUI

/// "Encontrados na rede": o que respondeu à busca (Xiongmai e ONVIF).
struct FoundDevices: View {
    @ObservedObject var model: DevicesModel
    /// Endereços já cadastrados no app.
    let addedHosts: Set<String>
    let onAdd: (Camera) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("Encontrados na rede").font(AppFont.heading).accessibilityAddTraits(.isHeader)
                if model.searching { ProgressView().controlSize(.small) }
            }
            VStack(alignment: .leading, spacing: 0) {
                if model.found.isEmpty && model.onvifFound.isEmpty {
                    empty
                } else {
                    ForEach(model.found) { device in
                        if device.id != model.found.first?.id { Divider() }
                        line(name: device.name.isEmpty ? device.ip : device.name, onvif: false,
                             info: "\(device.ip):\(device.port) · MAC \(device.mac)\(device.serial.isEmpty ? "" : " · CloudID \(device.serial)")",
                             ip: device.ip) { onAdd(model.camera(for: device)) }
                    }
                    ForEach(model.onvifFound) { device in
                        if device.id != model.onvifFound.first?.id || !model.found.isEmpty { Divider() }
                        line(name: device.name.isEmpty ? device.ip : device.name, onvif: true,
                             info: "\(device.ip):\(device.port)\(device.hardware.isEmpty ? "" : " · \(device.hardware)")",
                             ip: device.ip) { onAdd(model.camera(for: device)) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .themedCard()
            Text("Procura câmeras e NVRs Xiongmai e câmeras de outras marcas que falam ONVIF, na mesma rede do Mac. Ao adicionar, digite o usuário e a senha do equipamento.")
                .font(AppFont.body)
                .foregroundStyle(.secondary)
        }
    }

    private var empty: some View {
        Group {
            if model.searching {
                Text("Procurando câmeras e NVRs na rede do Mac…")
            } else if let message = model.message {
                Text(message)
            } else {
                Text("Clique em Procurar na rede para listar os equipamentos que respondem.")
            }
        }
        .foregroundStyle(.secondary)
        .padding(Space.l)
    }

    private func line(name: String, onvif: Bool, info: String, ip: String, add: @escaping () -> Void) -> some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.xs) {
                    Text(name)
                    if onvif {
                        Text("ONVIF")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, Space.xs)
                            .background(Theme.accent.opacity(0.15), in: Capsule())
                            .foregroundStyle(Theme.accent)
                            .help("Câmera de outra marca, que fala o padrão ONVIF")
                    }
                }
                Text(info)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            if addedHosts.contains(ip) {
                Label("Já adicionado", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
                    .font(AppFont.body)
            } else {
                Button("Adicionar…", action: add)
                    .accessibilityLabel(String(localized: "Adicionar \(name)"))
            }
        }
        .padding(Space.m)
    }
}
