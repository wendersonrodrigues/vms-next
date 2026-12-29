import SwiftUI
import UniformTypeIdentifiers

/// "Ajustes dos alertas", numa janela: notificações, alertas repetidos, IA, movimento e sons.
struct AlertSettingsView: View {
    @ObservedObject var center: AlarmCenter
    @EnvironmentObject private var store: CameraStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            preferences
            Divider()
            HStack {
                Spacer()
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Space.m)
        }
        // Cabe na menor janela do app (600 de altura); o formulário rola.
        .frame(width: 560, height: 520)
        // Um botão só tem um atalho: o Esc fica neste, escondido.
        .background {
            Button("Fechar") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var preferences: some View {
        Form {
            Section {
                Toggle(isOn: $center.enabled) {
                    FieldLabel(String(localized: "Receber alertas das câmeras"),
                               detail: String(localized: "O VMS Next precisa estar aberto (pode ficar minimizado) para receber os alertas."))
                }
                notificationPermission
            }
            Section {
                Toggle(isOn: $center.mergeDuplicates) {
                    FieldLabel(String(localized: "Juntar alertas repetidos"),
                               detail: String(localized: "Quando a mesma câmera avisa por ela e pelo NVR, mostra um alerta só, com o nome da câmera."))
                }
            }
            .disabled(!center.enabled)
            if center.mergeDuplicates, !store.groups.isEmpty {
                Section {
                    ForEach(store.standaloneCameras) { camera in
                        Picker(selection: Binding(
                            get: { store.linkedChannel(for: camera)?.id },
                            set: { store.link(camera, to: $0) }
                        )) {
                            Text("Não está no NVR").tag(Camera.ID?.none)
                            ForEach(store.groups, id: \.self) { group in
                                Section(group) {
                                    ForEach(store.channels(in: group)) { channel in
                                        Text(channel.displayName).tag(Optional(channel.id))
                                    }
                                }
                            }
                        } label: {
                            Label { Text(camera.name) } icon: { CameraGlyph() }
                        }
                    }
                } header: {
                    SectionTitle("Mesma câmera no NVR",
                                 info: String(localized: "Escolha o canal do NVR que mostra a mesma câmera. Assim o alerta que chega pelos dois aparece uma vez só, com o nome da câmera."))
                }
                .disabled(!center.enabled)
            }
            Section {
                Toggle(isOn: $center.analyzeWithAI) {
                    FieldLabel(String(localized: "Analisar a foto de cada alerta com IA"),
                               detail: String(localized: "Antes de avisar, o Mac pega uma foto da câmera e procura pessoas, rostos, veículos e animais com o Vision do macOS. Tudo no Mac, sem internet."))
                }
                Toggle(isOn: $center.notifyOnlyWhenFound) {
                    FieldLabel(String(localized: "Só notificar quando a IA achar algo"),
                               detail: String(localized: "Movimento sem pessoa, veículo ou animal na foto fica só no histórico, marcado como provável falso alarme."))
                }
                .disabled(!center.analyzeWithAI)
            } header: {
                Text("IA no Mac")
            }
            .disabled(!center.enabled)
            Section {
                Toggle(isOn: $center.macMotion) {
                    FieldLabel(String(localized: "Detectar movimento no Mac"),
                               detail: String(localized: "Para câmeras que só mandam o vídeo (como as Yoosee pelo ONVIF): o Mac acompanha o vídeo principal e cria o alerta quando algo se mexe. Usa um pouco de rede e processador enquanto o app está aberto."))
                }
                Picker("Sensibilidade", selection: $center.macMotionSensitivity) {
                    ForEach(MacMotionSensitivity.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!center.macMotion)
            } header: {
                SectionTitle("Câmeras sem alertas",
                             info: String(localized: "Mudança de luz na imagem toda (luz acesa, troca para o infravermelho) não conta como movimento."))
            }
            .disabled(!center.enabled)
            Section("Notificar no macOS") {
                ForEach(AlarmKind.allCases) { kind in
                    Toggle(isOn: Binding(
                        get: { center.notifyKinds.contains(kind) },
                        set: { on in
                            if on { center.notifyKinds.insert(kind) } else { center.notifyKinds.remove(kind) }
                        }
                    )) {
                        Label(kind.label, systemImage: kind.icon)
                    }
                }
            }
            .disabled(!center.enabled)
            Section {
                ForEach(AlarmKind.allCases) { kind in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { center.soundKinds.contains(kind) },
                            set: { on in if on { center.soundKinds.insert(kind) } else { center.soundKinds.remove(kind) } }
                        )) {
                            Label(kind.label, systemImage: kind.icon)
                        }
                        Spacer()
                        Menu {
                            ForEach(AlarmCenter.systemSounds, id: \.self) { name in
                                Button(name) { center.sounds[kind.rawValue] = name; center.playSound(for: kind) }
                            }
                            Divider()
                            Button("Arquivo de som…") { chooseSound(for: kind) }
                        } label: {
                            MenuLabel(title: soundTitle(kind))
                        }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .disabled(!center.soundKinds.contains(kind))
                        Button { center.playSound(for: kind) } label: { Image(systemName: "play.circle") }
                            .buttonStyle(.borderless)
                            .help("Ouvir")
                            .accessibilityLabel("Ouvir o som")
                    }
                }
            } header: {
                SectionTitle("Som no Mac", original: "Configurações de alarme",
                             info: String(localized: "Toca um som quando o alerta chega, mesmo com a janela fechada. Dá para usar um som do macOS ou um arquivo seu (WAV, MP3, AIFF)."))
            }
            .disabled(!center.enabled)
            if !center.deviceStatus.isEmpty {
                Section("Equipamentos") {
                    ForEach(center.deviceStatus.keys.sorted(), id: \.self) { name in
                        LabeledContent(name) {
                            Text(center.deviceStatus[name] ?? "")
                                .font(.caption)
                                .foregroundStyle([String(localized: "Recebendo alertas"), String(localized: "Recebendo alertas (ONVIF)"), AlarmCenter.macMotionStatus]
                                    .contains(center.deviceStatus[name] ?? "") ? Theme.success : Theme.warning)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func soundTitle(_ kind: AlarmKind) -> String {
        let name = center.sound(for: kind)
        return name.hasPrefix("/") ? URL(fileURLWithPath: name).lastPathComponent : name
    }

    private func chooseSound(for kind: AlarmKind) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        center.sounds[kind.rawValue] = url.path
        center.playSound(for: kind)
    }

    @ViewBuilder
    private var notificationPermission: some View {
        switch center.notificationsAllowed {
        case .some(true):
            Label("Notificações do macOS permitidas", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
        case .some(false):
            VStack(alignment: .leading, spacing: 6) {
                Label("Notificações do macOS bloqueadas", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                Text("Os alertas continuam aparecendo aqui e no menu lateral. Para receber os avisos do macOS, libere o VMS Next nos Ajustes de Notificações.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Abrir Ajustes de Notificações") { center.openNotificationSettings() }
            }
        case .none:
            Label("Verificando notificações do macOS…", systemImage: "bell")
                .foregroundStyle(.secondary)
        }
    }
}
