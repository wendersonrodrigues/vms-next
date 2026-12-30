import SwiftUI

struct NetworkView: View {
    @EnvironmentObject private var store: CameraStore
    @StateObject private var model: NetworkModel

    init(camera: Camera) {
        _model = StateObject(wrappedValue: NetworkModel(camera: camera))
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo da câmera…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                NetworkForm(model: model)
            }

            Divider()
            SettingsFooter(model)
        }
        .task {
            let store = store
            model.onAddressChanged = { [weak store] old, new in store?.changeHost(from: old, to: new) }
            await model.load()
        }
    }
}

struct NetworkForm: View {
    @ObservedObject var model: NetworkModel

    private var editable: Bool { model.decodingVerified && !model.saving }

    var body: some View {
        Form {
            Section {
                FieldPair {
                    CompactInfo(String(localized: "Interface"),
                                value: model.connectedByWifi ? "Wi-Fi" : String(localized: "Interface cabeada"),
                                detail: String(localized: "Por onde o VMS Next está falando com a câmera agora."))
                } second: {
                    if model.hasDHCP {
                        CompactToggle(String(localized: "Habilitar DHCP"), isOn: $model.dhcp,
                                      detail: String(localized: "O roteador escolhe o endereço. Pode mudar sozinho, o que faz o app perder a câmera."), pinned: true)
                            .disabled(!editable)
                    }
                }
                FieldPair(twoFrom: CompactLayout.longPair) {
                    address(String(localized: "Endereço IP"), text: $model.ip)
                } second: {
                    address(String(localized: "Máscara de sub-rede"), text: $model.mask)
                }
                if model.hasDNS {
                    FieldPair(twoFrom: CompactLayout.longPair) {
                        address("Gateway", text: $model.gateway)
                    } second: {
                        dns(String(localized: "DNS primário"), text: $model.dns1)
                    }
                    FieldPair(twoFrom: CompactLayout.longPair) {
                        dns(String(localized: "DNS secundário"), text: $model.dns2)
                    } second: {}
                } else {
                    FieldPair(twoFrom: CompactLayout.longPair) {
                        address("Gateway", text: $model.gateway)
                    } second: {}
                }
            } header: {
                SectionTitle("TCP/IP", info: model.connectedByWifi ? nil : String(localized: "Com DHCP o roteador escolhe o IP e ele pode mudar. Para câmeras de segurança, um IP fixo é mais confiável."))
            } footer: {
                if model.connectedByWifi {
                    Text("Estes endereços são do cabo de rede. Os do Wi-Fi ficam na tela Wi-Fi.").foregroundStyle(.secondary)
                }
            }

            Section("Portas") {
                FieldPair {
                    CompactInfo(String(localized: "Porta TCP (DVRIP)"), value: String(model.tcpPort))
                } second: {
                    NumberBox(String(localized: "Porta HTTP"), value: $model.httpPort, in: NetworkModel.portRange)
                        .disabled(!editable)
                }
                if model.onvifPort != nil {
                    FieldPair {
                        NumberBox(String(localized: "Porta ONVIF"), value: Binding(get: { model.onvifPort ?? 0 }, set: { model.onvifPort = $0 }),
                                  in: NetworkModel.portRange)
                            .disabled(!editable)
                    } second: {}
                } else if model.onvifProtect != nil {
                    // A Frente só manda o Enable; a porta fica no padrão da Xiongmai e não pode ser trocada.
                    FieldPair {
                        CompactInfo(String(localized: "Porta ONVIF"), value: "8899",
                                    detail: String(localized: "Padrão da câmera; este modelo não deixa trocar."))
                    } second: {}
                }
            }

            Section {
                CompactInfo(String(localized: "Endereço MAC"), value: model.mac.isEmpty ? "—" : model.mac)
                if model.onvifProtect != nil || model.highSpeedDownload != nil {
                    FieldPair {
                        if model.onvifProtect != nil { onvifPassword } else { highSpeed }
                    } second: {
                        if model.onvifProtect != nil, model.highSpeedDownload != nil { highSpeed }
                    }
                }
                if model.transferPlan != nil {
                    CompactPicker(String(localized: "Política de transmissão"),
                                  selection: Binding(get: { model.transferPlan ?? "" }, set: { model.transferPlan = $0 }),
                                  detail: String(localized: "Em rede lenta, a fluidez reduz a qualidade para o vídeo não travar.")) {
                        Text("Prioriza a qualidade (Pré qualidade)").tag("Quality")
                        Text("Prioriza a fluidez (Pré fluência)").tag("Fluency")
                        Text("Automático (Adaptativo)").tag("AutoAdapt")
                        Text("Prioriza a transmissão").tag("Transmission")
                        if let plan = model.transferPlan, !Self.plans.contains(plan) {
                            Text(plan).tag(plan)
                        }
                    }
                }
                if !model.hostName.isEmpty {
                    CompactInfo(String(localized: "Nome"), value: model.hostName)
                }
            }
            .disabled(!editable)

            if let message = model.error {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        .pageForm()
    }

    private static let plans: Set<String> = ["Quality", "Fluency", "AutoAdapt", "Transmission"]

    private var onvifPassword: some View {
        CompactToggle(String(localized: "Exigir senha no ONVIF"),
                      isOn: Binding(get: { model.onvifProtect ?? false }, set: { model.onvifProtect = $0 }),
                      detail: String(localized: "Desligado, qualquer aparelho da rede consegue ver a câmera pelo ONVIF sem senha."), pinned: true)
    }

    private var highSpeed: some View {
        CompactToggle(String(localized: "Download rápido"),
                      isOn: Binding(get: { model.highSpeedDownload ?? false }, set: { model.highSpeedDownload = $0 }),
                      detail: String(localized: "Baixa gravações mais rápido, usando mais da rede."))
    }

    private func address(_ title: String, text: Binding<String>) -> some View {
        CompactTextField(title, text: text, monospaced: true)
            .disabled(model.dhcp || !editable)
    }

    /// O DNS continua editável com DHCP ligado.
    private func dns(_ title: String, text: Binding<String>) -> some View {
        CompactTextField(title, text: text, monospaced: true)
            .disabled(!editable)
    }
}
