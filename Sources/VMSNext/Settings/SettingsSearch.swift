import Foundation

/// Busca de ajustes: as palavras de cada categoria são o título, o nome antigo, o subtítulo e os nomes dos
/// campos (nomes novos e do VMS antigo). Não cria modelos nem fala com o equipamento.
@MainActor
enum SettingsSearch {
    /// Vazio = todas. Sem diferenciar acento nem maiúscula.
    static func find(_ query: String, in categories: [SettingsCategory]) -> [SettingsCategory] {
        let wanted = fold(query.trimmingCharacters(in: .whitespaces))
        guard !wanted.isEmpty else { return categories }
        return categories.filter { category in words(category).contains { fold($0).contains(wanted) } }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func words(_ category: SettingsCategory) -> [String] {
        [category.title, category.original, category.subtitle] + fields(category)
    }

    /// Nas telas descritas por `ConfigFormSpecs` os nomes vêm da especificação; nas outras, os mesmos textos
    /// dos campos da tela.
    private static func fields(_ category: SettingsCategory) -> [String] {
        // Só para montar a especificação.
        let camera = Camera(name: "", host: "")
        switch category {
        case .exposure: return fields(ConfigFormSpecs.exposure(camera: camera))
        case .encoding: return fields(ConfigFormSpecs.encoding(camera: camera))
        case .volume: return fields(ConfigFormSpecs.volume(camera: camera))
        case .netServices: return fields(ConfigFormSpecs.networkServices(camera: camera))
        case .ptzSerial: return fields(ConfigFormSpecs.ptzSerial(camera: camera))
        case .imageParams: return imageParams
        case .overlay: return overlay
        case .recording: return recording(.recording)
        case .snapshot: return snapshot
        case .smartAlert: return smartAlert
        case .videoLoss: return event(.videoLoss)
        case .blind: return event(.blind) + [String(localized: "Sensibilidade")]
        case .vehicle:
            return event(.vehicle) + [String(localized: "Tempo de permanência"), "LoiterLatch"]
        case .face: return event(.face) + face
        case .abnormality: return abnormality
        case .manualAlarm: return event(.manualAlarm) + [String(localized: "Disparar agora")]
        case .alarmOutput: return alarmOutput
        case .disk: return disk
        case .dateTime: return dateTime
        case .maintenance: return maintenance
        case .users: return users
        case .defaults: return defaults
        case .network: return network
        case .wifi: return wifi
        case .version: return version
        case .digitalChannels: return digitalChannels
        case .channelMode: return channelMode
        case .channelStatus: return channelStatus
        }
    }

    private static func fields(_ spec: ConfigFormSpec) -> [String] {
        spec.sections.flatMap { section in
            [section.title] + section.fields.flatMap { [$0.title, $0.original].compactMap { $0 } + $0.searchNames }
        }
    }

    private static var imageParams: [String] {
        [String(localized: "Cores da imagem"), String(localized: "Brilho"), String(localized: "Contraste"),
         String(localized: "Saturação"), String(localized: "Matiz"), "Hue",
         String(localized: "Dia / Noite"), String(localized: "Modo dia/noite"),
         String(localized: "Sensibilidade da troca"), "DNC Threshold",
         String(localized: "Ajuste dia e noite"), "Day and night adjustment",
         String(localized: "Luz branca"), String(localized: "Brilho da luz branca"),
         String(localized: "Sensibilidade da luz"), String(localized: "Duração da luz ligada"),
         String(localized: "Orientação"), String(localized: "Espelhar"), String(localized: "Virar de cabeça para baixo"), "Girar",
         String(localized: "Exposição"), String(localized: "Compensação de contraluz"), "BLC / Luz de fundo",
         String(localized: "Anti-cintilação"), "Anti brilho"]
            + CameraParamsModel.knownDayNightModes.flatMap { [$0.label, $0.original] }
            + CameraParamsModel.nightModes.map(\.label)
    }

    private static var overlay: [String] {
        [String(localized: "Nome do canal"), String(localized: "Texto"), "Exibição do canal",
         String(localized: "Data e hora"), "Exibição do horário",
         String(localized: "Mostrar no ao vivo"), String(localized: "Gravar junto no vídeo"),
         String(localized: "Máscaras de privacidade (Máscara privac.)"), String(localized: "Texto extra (OSD)")]
    }

    private static func recording(_ kind: ScheduleKind) -> [String] {
        [String(localized: "Modo"), String(localized: "Tamanho de cada arquivo"), "Tamanho do pacote",
         kind.preLabel, String(localized: "Cópia de segurança"), "Redundância", String(localized: "Agenda semanal")]
            + kind.modes.map(\.1)
    }

    private static var snapshot: [String] {
        [String(localized: "Modo"), String(localized: "Intervalo"), String(localized: "Tempo de captura"),
         String(localized: "E-mail"), "FTP", String(localized: "Disco")]
    }

    /// Ações e tempos do alarme, comuns à detecção inteligente e aos outros alarmes.
    private static func alarmActions(_ specs: [SmartAlertModel.Spec]) -> [String] {
        specs.flatMap { [$0.title, $0.original].compactMap { $0 } }
    }

    private static var smartAlert: [String] {
        [String(localized: "Detecção de pessoas"), String(localized: "Detectar pessoas"), "HumanoidDetect",
         String(localized: "Sensibilidade"), String(localized: "Mostrar rastro"), "Mostrar traços",
         String(localized: "Mostrar área/linha no vídeo"), "ShowRule",
         String(localized: "Área ou linha de aviso"), "Rule", String(localized: "Tipo"), "alertArea / Cordão",
         String(localized: "Cruzamento"), "AlarmDirect",
         String(localized: "Detecção de movimento"), String(localized: "Detectar movimento"), "Habilitar",
         String(localized: "Voz do aviso"), "VoiceType", String(localized: "Repetir a voz"), "VoiceTipInterval",
         String(localized: "Ação da PTZ"),
         String(localized: "Horários em que o alarme fica ativo (Período)"),
         String(localized: "Horários em que a câmera pode tocar a voz de alarme")]
            + alarmActions(SmartAlertModel.actionSpecs + SmartAlertModel.delaySpecs)
    }

    private static func event(_ screen: EventScreen) -> [String] {
        screen.definitions.flatMap { [$0.title, $0.original] }
            + [String(localized: "Ativar"), String(localized: "Canais acionados"),
               String(localized: "Horários em que o alarme fica ativo (Período)")]
            + HandlerState.maskSpecs.flatMap { [$0.title, $0.original] }
            + alarmActions(SmartAlertModel.actionSpecs + SmartAlertModel.delaySpecs)
    }

    private static var face: [String] {
        [String(localized: "Rosto"), String(localized: "Menor rosto"), "FaceMinWid", String(localized: "Maior rosto"), "FaceMaxWid",
         String(localized: "Mostrar o quadro do rosto"), "ShowTrack", String(localized: "Área de detecção"), "FaceDetectArea"]
            + FaceFields.numberKeys + EventConfigView.numberSpecs.values.map(\.title)
    }

    /// Cada item da Anormalidade só tem algumas das ações.
    private static var abnormality: [String] {
        let definitions = EventScreen.abnormality.definitions
        let actions = Set(definitions.flatMap { $0.allowedActions ?? [] })
        let delays = Set(definitions.flatMap { $0.allowedDelays ?? [] })
        return definitions.flatMap { [$0.title, $0.original] + $0.originalNames.values }
            + alarmActions(SmartAlertModel.actionSpecs.filter { actions.contains($0.key) }
                           + SmartAlertModel.delaySpecs.filter { delays.contains($0.key) })
            + [String(localized: "Avisar com menos de"), String(localized: "Avisar com espaço livre abaixo de"), "Limite inferior",
               String(localized: "Reiniciar quando o cartão falhar"), "RebootEnable"]
    }

    private static var alarmOutput: [String] {
        [String(localized: "Saída"), String(localized: "Modo"), "Modo de alarme", String(localized: "Ligada agora"), "Estado"]
            + AlarmOutputModel.modes.map(\.label)
    }

    private static var disk: [String] {
        [String(localized: "Estado"), String(localized: "Em gravação"), String(localized: "Gravações de"), String(localized: "Uso"),
         String(localized: "Recuperar…"), String(localized: "Formatar…"),
         String(localized: "Quando o disco encher"), "Disco cheio",
         String(localized: "Sobrescrever as mais antigas"), String(localized: "Parar de gravar")]
            + DiskModel.types.map(\.label)
    }

    private static var dateTime: [String] {
        [String(localized: "Relógio"), String(localized: "Horário do equipamento"), String(localized: "Horário do Mac"),
         String(localized: "Diferença"), String(localized: "Fuso horário"),
         String(localized: "Equipamento"), String(localized: "Nome do equipamento"), "Device Name",
         String(localized: "Saída automática"), "Auto logoff",
         String(localized: "Sincronização automática"), String(localized: "Acertar automaticamente pela internet"), "NTP",
         String(localized: "Servidor"), "Auto Select Server / Custom", String(localized: "Servidor de horário"),
         String(localized: "Conferir a cada"), "UpdatePeriod",
         String(localized: "Formato e idioma"), String(localized: "Ordem da data"), "Formato de data",
         String(localized: "Separador da data"), "Separador", String(localized: "Formato da hora"), "Formato de hora",
         String(localized: "Horário de verão"), "DST", String(localized: "Idioma do equipamento"), "Idioma",
         String(localized: "Disco cheio"), "Hd cheio", String(localized: "Padrão de vídeo")]
    }

    private static var maintenance: [String] {
        [String(localized: "Reiniciar"), String(localized: "Reiniciar agora"),
         String(localized: "Manutenção automática"), String(localized: "Reiniciar automaticamente"), "Auto reboot",
         String(localized: "Horário"), String(localized: "Apagar gravações antigas"), "Auto delete",
         String(localized: "Atualização on-line"), String(localized: "Atualização on-line ligada"),
         String(localized: "Instalar atualizações sozinho"), String(localized: "Atualização automática"),
         String(localized: "Avisar sobre novas versões"), String(localized: "Prompt for latest updates"),
         String(localized: "Cópia das configurações (Importar e exportar configuração)"),
         String(localized: "Incluir a rede ao importar")]
    }

    private static var users: [String] {
        [String(localized: "Contas do equipamento (Usuários)"), String(localized: "Adicionar usuário"),
         String(localized: "Nome de usuário"), String(localized: "Senha"), String(localized: "Trocar senha"),
         String(localized: "Grupos e permissões"), String(localized: "Adicionar grupo"), String(localized: "Grupo")]
    }

    private static var defaults: [String] {
        [String(localized: "O que voltar ao padrão de fábrica"), String(localized: "Antes de restaurar, salve uma cópia"),
         String(localized: "Imagem"), "CameraPARAM", String(localized: "Qualidade do vídeo"), "Encode",
         String(localized: "Gravação"), "Record", String(localized: "Alarmes"), "Alarm", "PTZ", "CommPtz",
         String(localized: "Exibição no monitor"), "Preview", String(localized: "Sistema"), "General",
         String(localized: "Serviços de rede"), "NetServer", String(localized: "Rede"), "NetCommon",
         String(localized: "Contas e senhas"), "Account"]
    }

    private static var network: [String] {
        [String(localized: "Interface"), String(localized: "Habilitar DHCP"), "TCP/IP",
         String(localized: "Endereço IP"), String(localized: "Máscara de sub-rede"), "Gateway",
         String(localized: "DNS primário"), String(localized: "DNS secundário"),
         String(localized: "Portas"), String(localized: "Porta TCP (DVRIP)"), String(localized: "Porta HTTP"),
         String(localized: "Porta ONVIF"), "Porta onvif", String(localized: "Endereço MAC"),
         String(localized: "Exigir senha no ONVIF"), "OnvifProtect",
         String(localized: "Download rápido"), "Habilitar alta velocidade de download",
         String(localized: "Política de transmissão"), "Política de transmissão de rede"]
    }

    private static var wifi: [String] {
        [String(localized: "Rede atual"), String(localized: "Wi-Fi ligado"), "Habilitar",
         String(localized: "IP automático no Wi-Fi (DHCP)"), "DHCP", String(localized: "Rede (SSID)"),
         String(localized: "IP no Wi-Fi"), String(localized: "Máscara"), String(localized: "Gateway"),
         String(localized: "Senha do Wi-Fi"), String(localized: "Redes que a câmera enxerga")]
    }

    private static var version: [String] {
        [String(localized: "Informações do equipamento"), String(localized: "Capacidades…"),
         String(localized: "Varredura completa…")]
            + VersionModel.labels.flatMap { [$0.label, $0.key] }
    }

    private static var digitalChannels: [String] {
        [String(localized: "Canal"), String(localized: "Ativo"), String(localized: "Câmera"), String(localized: "Tipo"),
         String(localized: "Endereço IP"), String(localized: "Canal remoto"), String(localized: "Canal ativo (Habilitar)"),
         String(localized: "Nome (Nome cfg)"), String(localized: "Tipo de dispositivo"), String(localized: "Protocolo"),
         String(localized: "Porta"), String(localized: "Nome de usuário"),
         String(localized: "Procurar câmeras na rede do NVR (Procurar)"), String(localized: "Sincronizar lista do app…")]
    }

    private static var channelMode: [String] {
        [String(localized: "Modo"), String(localized: "Câmeras aceitas"), String(localized: "Reproduções ao mesmo tempo"),
         String(localized: "Em uso"), String(localized: "Sincronizar horário")]
    }

    private static var channelStatus: [String] {
        [String(localized: "Canal"), String(localized: "Resolução máxima"), String(localized: "Resolução atual"),
         String(localized: "Conexão")]
    }
}
