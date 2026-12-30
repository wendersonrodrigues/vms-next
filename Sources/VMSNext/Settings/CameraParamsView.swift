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
                form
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
                    withPhoto {
                        FieldPair(twoFrom: PhotoLayout.colorPair) {
                            CompactSlider(String(localized: "Brilho"), detail: String(localized: "Deixa a imagem toda mais clara ou mais escura."),
                                          value: $model.brightness, in: 0 ... 100)
                        } second: {
                            CompactSlider(String(localized: "Contraste"), detail: String(localized: "Diferença entre as partes claras e escuras."),
                                          value: $model.contrast, in: 0 ... 100)
                        }
                        FieldPair(twoFrom: PhotoLayout.colorPair) {
                            CompactSlider(String(localized: "Saturação"), detail: String(localized: "Intensidade das cores; 0 deixa em preto e branco."),
                                          value: $model.saturation, in: 0 ... 100)
                        } second: {
                            CompactSlider(String(localized: "Matiz"), detail: String(localized: "Puxa as cores para outro tom. Normalmente fica em 50."),
                                          value: $model.hue, in: 0 ... 100)
                        }
                    }
                }
            }
            if model.hasImageParams {
                Section("Dia / Noite") {
                    IllustratedRow {
                        dayNightFields
                    } picture: {
                        SettingPreview(night: dayNightPreview, caption: dayNightCaption, maxWidth: 264)
                    }
                }
            }
            if model.hasWhiteLight {
                Section("Luz branca") {
                    IllustratedRow {
                        OptionList(title: String(localized: "Modo"), selection: $model.nightMode) {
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
                    } picture: {
                        SettingPreview(night: nightPreview, caption: nightCaption, maxWidth: 264)
                    }
                    if model.nightMode == "Intelligent" {
                        FieldPair {
                            CompactPicker(String(localized: "Sensibilidade da luz"), selection: $model.triggerLevel,
                                          detail: String(localized: "Quão fácil uma pessoa detectada acende a luz branca.")) {
                                ForEach(model.triggerLevelOptions, id: \.value) { Text($0.label).tag($0.value) }
                            }
                        } second: {
                            CompactPicker(String(localized: "Duração da luz ligada"), selection: $model.triggerDuration,
                                          detail: String(localized: "Por quanto tempo a luz fica acesa depois de detectar alguém.")) {
                                ForEach(model.triggerDurationOptions, id: \.self) { Text("\($0) s").tag($0) }
                            }
                        }
                    }
                    if model.nightMode != "Close" {
                        FieldPair {
                            NumberBox(String(localized: "Brilho da luz branca"), value: whole($model.lightBrightness), in: 0 ... 100, unit: "%",
                                      detail: String(localized: "Força do LED branco quando ele acende à noite."))
                        } second: {}
                    }
                }
            }
            if model.hasImageParams {
                Section("Orientação") {
                    // Sem as cores, a foto fica aqui, junto do que muda nela.
                    if model.hasColor {
                        FieldPair { mirrorToggle } second: { flipToggle }
                    } else {
                        withPhoto {
                            mirrorToggle
                            flipToggle
                        }
                    }
                }
                Section("Exposição") {
                    IllustratedRow {
                        CompactToggle(String(localized: "Compensação de contraluz"), isOn: $model.backlight,
                                      detail: String(localized: "Clareia quem está na frente de uma janela ou portão iluminado."))
                        CompactToggle(String(localized: "Anti-cintilação"), isOn: $model.antiFlicker,
                                      detail: String(localized: "Evita a imagem piscando sob lâmpadas fluorescentes ou LED."))
                    } picture: {
                        SettingPreview(backlight: model.backlight,
                                       caption: model.backlight ? String(localized: "Contraluz ligada: a pessoa no portão claro aparece")
                                           : String(localized: "Sem compensação: quem está no portão claro vira sombra"),
                                       maxWidth: 264)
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
        .pageForm()
    }

    /// Uma linha do formulário: a foto e, ao lado ou embaixo, os ajustes que a mudam.
    private func withPhoto(@ViewBuilder _ adjustments: () -> some View) -> some View {
        PhotoLayout {
            ImagePreview(preview: preview, name: model.camera.displayName, edited: model.editedImage,
                         nightInColor: model.nightInColor)
            VStack(alignment: .leading, spacing: Space.m, content: adjustments)
        }
    }

    private var mirrorToggle: some View {
        CompactToggle(String(localized: "Espelhar"), isOn: $model.mirror, detail: String(localized: "Inverte a imagem da esquerda para a direita."))
    }

    private var flipToggle: some View {
        CompactToggle(String(localized: "Virar de cabeça para baixo"), isOn: $model.flip,
                      detail: String(localized: "Use quando a câmera estiver instalada no teto ou invertida."))
    }

    /// Para as caixas de número; só converte.
    private func whole(_ value: Binding<Double>) -> Binding<Int> {
        Binding(get: { Int(value.wrappedValue.rounded()) }, set: { value.wrappedValue = Double($0) })
    }

    @ViewBuilder
    private var dayNightFields: some View {
        // Mesma lista do "Modo dia/noite" do VMS antigo; só os modos que a câmera tem.
        OptionList(title: String(localized: "Modo dia/noite"), detail: String(localized: "Como a câmera se comporta quando escurece."),
                   selection: $model.dayNight) {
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
        }
        // Como no VMS antigo: nos modos normais o controle é o limiar (DNC Threshold);
        // nos de luz dupla, o "Ajuste dia e noite".
        let doubleLightMode = (3 ... 5).contains(model.dayNight)
        if model.hasDayNightThreshold && (!doubleLightMode || !model.hasDayNightAdjust) {
            // O limiar (DncThr) vai de 10 a 50.
            NumberBox(String(localized: "Sensibilidade da troca"), value: whole($model.dayNightThreshold), in: 10 ... 50,
                      detail: String(localized: "Com que escuridão a câmera passa para o modo noturno."))
                .frame(maxWidth: 240)
        }
        if doubleLightMode || !model.hasDayNightThreshold { dayNightAdjustRow }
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
            let current = Int(model.dayNightAdjust)
            CompactPicker(String(localized: "Ajuste dia e noite"), selection: whole($model.dayNightAdjust),
                          detail: String(localized: "Quão cedo a câmera troca entre o modo dia e o noturno conforme a luz (1 a 5).")) {
                // Um valor do equipamento fora da faixa também aparece: a lista não fica vazia.
                ForEach(Set(1 ... 5).union([current]).sorted(), id: \.self) { Text("\($0)").tag($0) }
            }
            // Perto do nome, como a caixa da sensibilidade.
            .frame(maxWidth: 240)
        }
    }
}

/// Mostra o JSON de configuração lido da câmera, com botão para copiar.
struct DiagnosticSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diagnóstico").font(AppFont.heading)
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
