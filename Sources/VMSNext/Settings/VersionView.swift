import SwiftUI

/// "Versão": SystemInfo (código 1020) com modelo, firmware, número de série e tempo ligado.
@MainActor
final class VersionModel: ObservableObject {
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var rows: [(label: String, value: String)] = []

    let camera: Camera
    @Published var capabilitiesText: String?
    /// Varredura completa em andamento: pedidos feitos e total.
    @Published var scanProgress: (done: Int, total: Int)?

    func scan() async {
        scanProgress = (0, 1)
        let text = await DeviceScan.run(camera: camera) { [weak self] done, total in self?.scanProgress = (done, total) }
        scanProgress = nil
        capabilitiesText = text
    }

    /// Campos conhecidos, na ordem em que aparecem; os demais vêm depois com o nome original.
    static let labels: [(key: String, label: String)] = [
        ("HardWare", String(localized: "Modelo")),
        ("SoftWareVersion", "Firmware"),
        ("BuildTime", String(localized: "Data do firmware")),
        ("SerialNo", String(localized: "Número de série")),
        ("HardWareVersion", String(localized: "Versão do hardware")),
        ("DeviceRunTime", String(localized: "Tempo ligado")),
        ("VideoInChannel", String(localized: "Canais de vídeo (analógicos)")),
        ("DigChannel", String(localized: "Canais digitais")),
        ("AlarmInChannel", String(localized: "Entradas de alarme")),
        ("AlarmOutChannel", String(localized: "Saídas de alarme")),
        ("EncryptVersion", String(localized: "Versão de criptografia")),
        ("UpdataTime", String(localized: "Última atualização")),
    ]

    init(camera: Camera) {
        self.camera = camera
    }

    var asText: String {
        "\(camera.displayName)\n" + rows.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
    }

    func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let client = try await DeviceSessions.shared.client(for: camera)
            let response = try await client.command(code: 1020, name: "SystemInfo", payload: nil)
            guard let info = response["SystemInfo"] as? [String: Any] else { throw DVRIPError.invalidResponse }

            var result: [(String, String)] = []
            for (key, label) in Self.labels {
                guard let raw = info[key] else { continue }
                result.append((label, Self.format(key: key, raw)))
            }
            let known = Set(Self.labels.map(\.key))
            for key in info.keys.sorted() where !known.contains(key) {
                result.append((key, Self.format(key: key, info[key] as Any)))
            }
            rows = result
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func format(key: String, _ value: Any) -> String {
        if key == "DeviceRunTime", let minutes = ConfigValue.int(value) {
            let days = minutes / 1440
            let hours = (minutes % 1440) / 60
            return days > 0 ? String(localized: "\(days) dias e \(hours) h") : String(localized: "\(hours) h e \(minutes % 60) min")
        }
        switch value {
        case let text as String: return text.isEmpty ? "—" : text
        case let number as NSNumber: return number.stringValue
        default:
            let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
            return data.map { String(decoding: $0, as: UTF8.self) } ?? "—"
        }
    }
}

struct VersionView: View {
    @StateObject private var model: VersionModel

    init(camera: Camera) {
        _model = StateObject(wrappedValue: VersionModel(camera: camera))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo da câmera…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    Section("Informações do equipamento") {
                        // Número de série e valores compridos ficam na linha toda.
                        FieldPairs(Array(model.rows.indices), twoFrom: CompactLayout.longPair, wide: { isWide(model.rows[$0]) }) { index in
                            CompactInfo(model.rows[index].label, value: model.rows[index].value)
                        }
                    }
                    if let error = model.error {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.warning)
                        }
                    }
                }
                .pageForm()
            }

            Divider()
            HStack {
                FooterTools(disabled: model.loading, reload: { Task { await model.load() } })
                if let progress = model.scanProgress {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        .frame(width: 140)
                    Text("\(progress.done) de \(progress.total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Varredura completa…") {
                    Task { await model.scan() }
                }
                .disabled(model.scanProgress != nil)
                .help("Pede ao equipamento todas as configurações conhecidas e mostra quais ele tem. Só leitura; leva cerca de um minuto.")
                Button("Capacidades…") {
                    Task { capabilitiesText = await DeviceCapabilities.diagnostic(camera: model.camera) }
                }
                .help("O que este equipamento informa que suporta. Envie o resultado para ajustar as telas.")
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.asText, forType: .string)
                }
                .disabled(model.rows.isEmpty)
            }
            .padding(Space.m)
            .pageColumn()
        }
        .task { await model.load() }
        .sheet(isPresented: Binding(get: { capabilitiesText != nil }, set: { if !$0 { capabilitiesText = nil } })) {
            DiagnosticSheet(text: capabilitiesText ?? "").sheetControls()
        }
    }

    private func isWide(_ row: (label: String, value: String)) -> Bool {
        row.label == String(localized: "Número de série") || CompactInfo.isLong(row.value)
    }

    private var capabilitiesText: String? {
        get { model.capabilitiesText }
        nonmutating set { model.capabilitiesText = newValue }
    }
}
