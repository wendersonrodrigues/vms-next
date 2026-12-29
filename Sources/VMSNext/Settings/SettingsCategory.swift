import Foundation

/// Categorias de configuração da câmera; as próximas fases entram aqui.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case imageParams
    case exposure
    case encoding
    case volume
    case overlay
    case recording
    case snapshot
    case smartAlert
    case videoLoss
    case blind
    case vehicle
    case face
    case abnormality
    case alarmOutput
    case manualAlarm
    case disk
    case dateTime
    case maintenance
    case users
    case defaults
    case network
    case netServices
    case wifi
    case ptzSerial
    case version
    // Só no NVR, como no VMS antigo.
    case digitalChannels
    case channelMode
    case channelStatus

    var id: String { rawValue }
    var title: String {
        switch self {
        case .imageParams: return String(localized: "Imagem e visão noturna")
        case .exposure: return String(localized: "Exposição e ajustes finos")
        case .encoding: return String(localized: "Qualidade do vídeo e som")
        case .volume: return String(localized: "Volume")
        case .netServices: return String(localized: "Serviços de rede")
        case .wifi: return String(localized: "Wi-Fi")
        case .ptzSerial: return String(localized: "PTZ por cabo")
        case .overlay: return String(localized: "Texto na imagem")
        case .recording: return String(localized: "Gravação")
        case .snapshot: return String(localized: "Fotos automáticas")
        case .smartAlert: return String(localized: "Detecção inteligente")
        case .videoLoss: return String(localized: "Perda de vídeo")
        case .manualAlarm: return String(localized: "Alarme manual")
        case .blind: return String(localized: "Câmera bloqueada")
        case .vehicle: return String(localized: "Detecção de veículos")
        case .face: return String(localized: "Detecção de rosto")
        case .abnormality: return String(localized: "Problemas no equipamento")
        case .alarmOutput: return String(localized: "Saída de alarme")
        case .disk: return String(localized: "Disco / cartão")
        case .dateTime: return String(localized: "Sistema e horário")
        case .maintenance: return String(localized: "Manutenção")
        case .users: return String(localized: "Usuários")
        case .defaults: return String(localized: "Restaurar padrão")
        case .network: return String(localized: "Rede")
        case .version: return String(localized: "Informações")
        case .digitalChannels: return String(localized: "Câmeras do NVR")
        case .channelMode: return String(localized: "Modo dos canais")
        case .channelStatus: return String(localized: "Estado dos canais")
        }
    }

    /// Nome da mesma tela no VMS antigo, para quem está acostumado com ele.
    var original: String {
        switch self {
        case .imageParams: return "Parâmetros da cam"
        case .exposure: return "Parâmetros da cam"
        case .encoding: return "Mídia"
        case .volume: return "Volume"
        case .netServices: return "Rede (Nuvem, RTSP, Wifi…)"
        case .wifi: return "Wifi"
        case .ptzSerial: return "Config. de PTZ"
        case .overlay: return "Sobrepor"
        case .recording: return "Config. de gravação"
        case .snapshot: return "Config. de foto"
        case .smartAlert: return "Smart alert"
        case .videoLoss: return "Video Loss"
        case .blind: return "Video Blind"
        case .vehicle: return "CarShape Detect"
        case .face: return "Face Detection"
        case .abnormality: return "Anormalidade"
        case .alarmOutput: return "Saída de alarme"
        case .manualAlarm: return "Alarme de rede (NetAlarm)"
        case .disk: return "Gerenciamento de disco"
        case .dateTime: return "Config. do sistema"
        case .maintenance: return "Manutenção"
        case .users: return "Usuários"
        case .defaults: return "Padrão"
        case .network: return "Rede"
        case .version: return "Versão"
        case .digitalChannels: return "Canal digital"
        case .channelMode: return "Modo de canal"
        case .channelStatus: return "Status do canal"
        }
    }

    var subtitle: String {
        switch self {
        case .imageParams: return String(localized: "Brilho, cores, espelhar e modo noturno")
        case .exposure: return String(localized: "Exposição, ganho, ruído e filtro IR")
        case .encoding: return String(localized: "Resolução, compressão, FPS e áudio")
        case .volume: return String(localized: "Alto-falante e microfone da câmera")
        case .netServices: return String(localized: "Nuvem, RTSP, filtro de IP, e-mail, FTP e alertas no celular")
        case .wifi: return String(localized: "Procurar redes e trocar o Wi-Fi da câmera")
        case .ptzSerial: return String(localized: "Protocolo e porta serial RS485 do motor")
        case .overlay: return String(localized: "Nome do canal e data/hora sobre o vídeo")
        case .recording: return String(localized: "Quando gravar e tamanho dos arquivos")
        case .snapshot: return String(localized: "Captura de fotos por horário ou intervalo")
        case .smartAlert: return String(localized: "Movimento, pessoas e o que fazer ao detectar")
        case .videoLoss: return String(localized: "Aviso quando a imagem do canal some")
        case .blind: return String(localized: "Aviso quando a lente é coberta")
        case .vehicle: return String(localized: "Aviso quando aparece um carro ou moto")
        case .face: return String(localized: "Aviso quando a câmera vê um rosto")
        case .abnormality: return String(localized: "Disco, rede e conflito de IP")
        case .alarmOutput: return String(localized: "Sirene, luz ou relé ligados ao equipamento")
        case .manualAlarm: return String(localized: "Disparar o alarme pelo Mac e o que ele faz")
        case .disk: return String(localized: "Espaço livre, estado e disco cheio")
        case .dateTime: return String(localized: "Relógio, fuso, nome e idioma do equipamento")
        case .maintenance: return String(localized: "Reiniciar e reinício automático")
        case .users: return String(localized: "Contas e senhas do equipamento")
        case .defaults: return String(localized: "Voltar configurações de fábrica")
        case .network: return String(localized: "Endereço IP, DNS e portas")
        case .version: return String(localized: "Modelo, firmware e número de série")
        case .digitalChannels: return String(localized: "Quais câmeras estão ligadas em cada canal")
        case .channelMode: return String(localized: "Quantos canais e em que resolução o NVR aceita")
        case .channelStatus: return String(localized: "Conexão e resolução de cada canal")
        }
    }

    var group: SettingsGroup {
        switch self {
        case .imageParams, .exposure, .overlay: return .image
        case .encoding, .volume, .recording, .snapshot, .disk: return .storage
        case .smartAlert, .videoLoss, .blind, .vehicle, .face, .abnormality, .alarmOutput, .manualAlarm: return .alarms
        case .digitalChannels, .channelMode, .channelStatus: return .channels
        case .dateTime, .maintenance, .users, .defaults, .network, .netServices, .wifi, .ptzSerial, .version: return .device
        }
    }
    /// Funções de SystemFunction que liberam a tela (basta uma). Vazio = sempre aparece.
    var requiredFunctions: [String] {
        switch self {
        case .smartAlert: return ["AlarmFunction.MotionDetect", "AlarmFunction.HumanDection", "AlarmFunction.HumanDectionNVRNew"]
        case .videoLoss: return ["AlarmFunction.LossDetect"]
        case .blind: return ["AlarmFunction.BlindDetect"]
        case .vehicle: return ["AlarmFunction.CarShapeDetection"]
        case .volume: return ["OtherFunction.SupportSetVolume", "OtherFunction.SupportSetInVolume"]
        case .wifi: return ["NetServerFunction.NetWifi"]
        // Como no VMS antigo: só nas câmeras que informam a detecção de rosto.
        case .face: return ["AlarmFunction.FaceDetect", "OtherFunction.SupportFaceDetect", "OtherFunction.SupportFaceDetectV2"]
        case .abnormality: return ["AlarmFunction.StorageNotExist", "AlarmFunction.StorageFailure",
                                   "AlarmFunction.NetAbort", "AlarmFunction.NetIpConflict"]
        case .ptzSerial: return ["CommFunction.CommRS485", "CommFunction.CommRS232"]
        default: return []
        }
    }

    /// Só depois de ler o equipamento se sabe se ele tem a tela.
    var dependsOnDevice: Bool { !requiredFunctions.isEmpty || self == .alarmOutput }

    /// Como no VMS antigo: a tela só aparece se o equipamento tiver a função.
    func isSupported(by profile: DeviceCapabilities.Profile) -> Bool {
        // Saída de alarme: só com sirene/relé (SystemInfo.AlarmOutChannel > 0).
        if self == .alarmOutput, let outputs = profile.alarmOutputs, outputs == 0 { return false }
        return requiredFunctions.isEmpty || requiredFunctions.contains { profile.supports($0) }
    }

    var icon: String {
        switch self {
        case .imageParams: return "camera.aperture"
        case .exposure: return "sun.max"
        case .encoding: return "film"
        case .volume: return "speaker.wave.2"
        case .netServices: return "antenna.radiowaves.left.and.right"
        case .wifi: return "wifi"
        case .ptzSerial: return "cable.connector"
        case .overlay: return "textformat"
        case .recording: return "record.circle"
        case .snapshot: return "camera"
        case .smartAlert: return "figure.walk.motion"
        case .videoLoss: return "video.slash"
        case .blind: return "eye.slash"
        case .vehicle: return "car"
        case .face: return "face.dashed"
        case .abnormality: return "exclamationmark.triangle"
        case .alarmOutput: return "light.beacon.max"
        case .manualAlarm: return "bell.and.waves.left.and.right"
        case .disk: return "internaldrive"
        case .dateTime: return "clock"
        case .maintenance: return "wrench.and.screwdriver"
        case .users: return "person.2"
        case .defaults: return "arrow.counterclockwise"
        case .network: return "network"
        case .version: return "info.circle"
        case .digitalChannels: return "video.badge.plus"
        case .channelMode: return "square.grid.3x3"
        case .channelStatus: return "dot.radiowaves.left.and.right"
        }
    }
}

/// O que está sendo configurado: uma câmera avulsa, o NVR em si ou um canal do NVR.
enum SettingsScope {
    case camera
    case recorder
    case channel

    var categories: [SettingsCategory] {
        switch self {
        case .camera: return [.imageParams, .exposure, .overlay, .encoding, .volume, .recording, .snapshot, .smartAlert, .face, .blind, .videoLoss, .abnormality, .alarmOutput, .manualAlarm, .disk, .dateTime, .maintenance, .users, .defaults, .network, .netServices, .wifi, .ptzSerial, .version]
        case .recorder: return [.digitalChannels, .channelStatus, .channelMode, .smartAlert, .blind, .videoLoss, .vehicle, .face, .abnormality, .alarmOutput, .manualAlarm, .disk, .dateTime, .maintenance, .users, .defaults, .network, .netServices, .version]
        case .channel: return [.imageParams, .exposure, .overlay, .encoding, .recording, .snapshot, .smartAlert, .videoLoss, .blind, .vehicle, .face]
        }
    }
}

/// Alvo da janela de configurações; `camera` é o canal (ou, para o NVR, qualquer canal dele).
struct SettingsTarget: Identifiable {
    let id = UUID()
    let camera: Camera
    let scope: SettingsScope

    /// "Configurações da câmera", "do NVR" ou "do canal".
    var kindLabel: String {
        switch scope {
        case .recorder: return String(localized: "Configurações do NVR")
        case .channel: return String(localized: "Configurações do canal do NVR")
        case .camera: return String(localized: "Configurações da câmera")
        }
    }

    var icon: String { scope == .recorder ? "server.rack" : "video.fill" }

    var title: String {
        switch scope {
        case .recorder: return camera.group ?? camera.host
        case .camera, .channel: return camera.displayName
        }
    }
}
