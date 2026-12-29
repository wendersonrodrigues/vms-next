import SwiftUI

struct CameraParamsView: View {
    @StateObject private var model: CameraParamsModel
    @StateObject private var preview = ImagePreviewModel(grab: { await ThumbnailGrabber.shared.grab($0) })
    @EnvironmentObject private var store: CameraStore

    init(camera: Camera) {
        _model = StateObject(wrappedValue: CameraParamsModel(camera: camera))
    }

    /// O que faz a prévia pedir outra foto; nil enquanto lê ou grava.
    private struct PhotoRequest: Equatable {
        let values: ImageSettings
        let saves, attempt: Int
    }

    var body: some View {
        let request = model.busy ? nil
            : model.deviceImage.map { PhotoRequest(values: $0, saves: model.saves, attempt: preview.attempt) }
        VStack(spacing: 0) {
            if model.loading {
                ProgressView("Lendo da câmera…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { area in
                    VStack(spacing: 0) {
                        if model.hasColor || model.hasImageParams {
                            ImagePreview(preview: preview, name: model.camera.displayName, edited: model.editedImage,
                                         nightInColor: model.nightInColor, available: area.size)
                        }
                        form
                    }
                }
            }

            Divider()
            SettingsFooter(model)
        }
        .task { await model.load() }
        // Sair da tela ou começar a gravar cancela o pedido em curso.
        .task(id: request) {
            guard let request else { return }
            ThumbnailGrabber.shared.store = store
            await preview.load(model.camera, values: request.values, saves: request.saves)
        }
    }

    private var form: some View {
        Form {
            if model.hasColor {
                Section("Cores da imagem") {
                    slider(String(localized: "Brilho"), detail: String(localized: "Deixa a imagem toda mais clara ou mais escura."), value: $model.brightness)
                    slider(String(localized: "Contraste"), detail: String(localized: "Diferença entre as partes claras e escuras."), value: $model.contrast)
                    slider(String(localized: "Saturação"), detail: String(localized: "Intensidade das cores; 0 deixa em preto e branco."), value: $model.saturation)
                    slider(String(localized: "Matiz"), original: "Hue", detail: String(localized: "Puxa as cores para outro tom. Normalmente fica em 50."), value: $model.hue)
                }
            }
            if model.hasImageParams {
                Section("Dia / Noite") {
                    previewRow(SettingPreview(night: dayNightPreview, caption: dayNightCaption))
                    // Mesma lista do "Modo dia/noite" do VMS antigo; só os modos que a câmera tem.
                    Picker(selection: $model.dayNight) {
                        ForEach(model.visibleDayNightOptions, id: \.value) { option in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label)
                                if !option.detail.isEmpty, option.value == model.dayNight {
                                    Text(option.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .help(option.detail)
                            .tag(option.value)
                        }
                    } label: {
                        FieldLabel(String(localized: "Modo dia/noite"), original: "Modo dia/noite",
                                   detail: String(localized: "Como a câmera se comporta quando escurece."))
                    }
                    .pickerStyle(.radioGroup)
                    // Como no VMS antigo: nos modos normais o controle é o limiar (DNC Threshold);
                    // nos de luz dupla, o "Ajuste dia e noite".
                    let doubleLightMode = (3 ... 5).contains(model.dayNight)
                    if model.hasDayNightThreshold && (!doubleLightMode || !model.hasDayNightAdjust) {
                        slider(String(localized: "Sensibilidade da troca"), original: "DNC Threshold",
                               detail: String(localized: "Com que escuridão a câmera passa para o modo noturno."), value: $model.dayNightThreshold,
                               range: 10 ... 50)
                    }
                    if doubleLightMode || !model.hasDayNightThreshold { dayNightAdjustRow }
                }
            }
            if model.hasWhiteLight {
                Section("Luz branca") {
                    previewRow(SettingPreview(night: nightPreview, caption: nightCaption))
                    Picker("Modo", selection: $model.nightMode) {
                        ForEach(model.nightModeOptions, id: \.value) { option in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label)
                                if !option.detail.isEmpty, option.value == model.nightMode {
                                    Text(option.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .help(option.detail)
                            .tag(option.value)
                        }
                    }
                    .pickerStyle(.radioGroup)

                    if model.nightMode != "Close" {
                        slider(String(localized: "Brilho da luz branca"), detail: String(localized: "Força do LED branco quando ele acende à noite."), value: $model.lightBrightness)
                    }
                    if model.nightMode == "Intelligent" {
                        Picker(selection: $model.triggerLevel) {
                            ForEach(model.triggerLevelOptions, id: \.value) { Text($0.label).tag($0.value) }
                        } label: {
                            FieldLabel(String(localized: "Sensibilidade da luz"), detail: String(localized: "Quão fácil uma pessoa detectada acende a luz branca."))
                        }
                        Picker(selection: $model.triggerDuration) {
                            ForEach(model.triggerDurationOptions, id: \.self) { Text("\($0) s").tag($0) }
                        } label: {
                            FieldLabel(String(localized: "Duração da luz ligada"), detail: String(localized: "Por quanto tempo a luz fica acesa depois de detectar alguém."))
                        }
                    }
                }
            }
            if model.hasImageParams {
                Section("Orientação") {
                    Toggle(isOn: $model.mirror) {
                        FieldLabel(String(localized: "Espelhar"), original: "Espelhar", detail: String(localized: "Inverte a imagem da esquerda para a direita."))
                    }
                    Toggle(isOn: $model.flip) {
                        FieldLabel(String(localized: "Virar de cabeça para baixo"), original: "Girar", detail: String(localized: "Use quando a câmera estiver instalada no teto ou invertida."))
                    }
                }
                Section("Exposição") {
                    previewRow(SettingPreview(backlight: model.backlight,
                                              caption: model.backlight ? String(localized: "Contraluz ligada: a pessoa no portão claro aparece")
                                                  : String(localized: "Sem compensação: quem está no portão claro vira sombra")))
                    Toggle(isOn: $model.backlight) {
                        FieldLabel(String(localized: "Compensação de contraluz"), original: "BLC / Luz de fundo",
                                   detail: String(localized: "Clareia quem está na frente de uma janela ou portão iluminado."))
                    }
                    Toggle(isOn: $model.antiFlicker) {
                        FieldLabel(String(localized: "Anti-cintilação"), original: "Anti brilho",
                                   detail: String(localized: "Evita a imagem piscando sob lâmpadas fluorescentes ou LED."))
                    }
                }
            }
            if let error = model.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Pré-visualização ilustrativa centralizada no topo da seção.
    private func previewRow(_ preview: SettingPreview) -> some View {
        HStack {
            Spacer()
            preview
            Spacer()
        }
    }

    private var dayNightPreview: SettingPreview.Night {
        switch model.dayNight {
        case 1, 4: return .color
        case 2, 3: return .dualLight
        default: return .infrared
        }
    }

    private var dayNightCaption: String {
        model.dayNightOptions.first { $0.value == model.dayNight }.map { String(localized: "À noite: \($0.label.lowercased())") } ?? String(localized: "Modo do equipamento")
    }

    private var nightPreview: SettingPreview.Night {
        switch model.nightMode {
        case "Auto": return .color
        case "Intelligent": return .dualLight
        default: return .infrared
        }
    }

    private var nightCaption: String {
        switch model.nightMode {
        case "Auto": return String(localized: "Visão noturna colorida: luz branca acesa, imagem em cores")
        case "Intelligent": return String(localized: "Luz dupla: infravermelho e, ao detectar alguém, acende a luz e fica colorido")
        default: return String(localized: "Infravermelho: imagem em preto e branco, sem luz visível")
        }
    }

    /// "Ajuste dia e noite": de 1 a 5, quão cedo a câmera troca entre o modo dia e o noturno.
    @ViewBuilder
    private var dayNightAdjustRow: some View {
        if model.hasDayNightAdjust {
            HStack(alignment: .top) {
                FieldLabel(String(localized: "Ajuste dia e noite"), original: "Day and night adjustment",
                           detail: String(localized: "Quão cedo a câmera troca entre o modo dia e o noturno conforme a luz (1 a 5)."))
                    .frame(width: 260, alignment: .leading)
                Slider(value: $model.dayNightAdjust, in: 1 ... 5, step: 1)
                Text("\(Int(model.dayNightAdjust))").monospacedDigit().frame(width: 32, alignment: .trailing)
            }
        }
    }

    /// O limiar dia/noite (DncThr) vai de 10 a 50 no VMS antigo; o resto, de 0 a 100.
    private func slider(_ title: String, original: String? = nil, detail: String? = nil, value: Binding<Double>,
                        range: ClosedRange<Double> = 0 ... 100) -> some View {
        HStack(alignment: .top) {
            FieldLabel(title, original: original, detail: detail).frame(width: 260, alignment: .leading)
            Slider(value: value, in: min(range.lowerBound, value.wrappedValue) ... max(range.upperBound, value.wrappedValue), step: 1)
            Text("\(Int(value.wrappedValue))").monospacedDigit().frame(width: 32, alignment: .trailing)
        }
    }
}

/// Mostra o JSON de configuração lido da câmera, com botão para copiar.
struct DiagnosticSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diagnóstico").font(.headline)
            Text("Configurações lidas da câmera, sem senhas. Copie e envie para análise.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.s)
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.small))
            HStack {
                Spacer()
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 560, height: 480)
    }
}
