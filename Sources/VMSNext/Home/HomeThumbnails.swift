import AppKit

enum ThumbnailResult {
    case image(CGImage), noAnswer, refused, noPassword
}

/// A miniatura de uma câmera. A imagem e o horário são os do último quadro que chegou.
struct Thumbnail {
    enum Problem { case noAnswer, refused, noPassword }

    var image: NSImage?
    var date: Date?
    var lastTry: Date?
    var problem: Problem?
}

/// Miniaturas das câmeras do Início, só na memória. Pede quadros entre `start()` e `stop()`.
@MainActor
final class HomeThumbnails: ObservableObject {
    static let shared = HomeThumbnails(grab: { await ThumbnailGrabber.shared.grab($0) })

    @Published private(set) var items: [Camera.ID: Thumbnail] = [:]

    private let grab: @MainActor (Camera) async -> ThumbnailResult
    private let now: () -> Date
    private var cameras: [Camera] = []
    /// Pedidos em curso. O número separa a resposta de um pedido cancelado da do pedido novo.
    private var running: [Camera.ID: (number: Int, task: Task<Void, Never>)] = [:]
    private var requests = 0
    /// Último pedido feito até o `retryRefused()` mais recente: os até este número podem ter usado a senha antiga.
    private var retried = 0
    private var passwordRevision: Int?
    private var timer: Timer?

    init(grab: @escaping @MainActor (Camera) async -> ThumbnailResult, now: @escaping () -> Date = Date.init) {
        self.grab = grab
        self.now = now
    }

    func update(cameras all: [Camera]) {
        let list = ThumbnailQueue.cameras(from: all)
        for old in cameras {
            if let new = list.first(where: { $0.id == old.id }), Self.sameConnection(old, new) { continue }
            running.removeValue(forKey: old.id)?.task.cancel()
            if items[old.id] != nil { items[old.id] = nil }
        }
        cameras = list
        pump()
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pump() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        pump()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        running.values.forEach { $0.task.cancel() }
        running = [:]
    }

    /// Senha mudou ou "Verificar de novo".
    func retryRefused() {
        retried = requests
        for (id, item) in items where item.problem == .refused || item.problem == .noPassword {
            items[id]?.problem = nil
            items[id]?.lastTry = nil
        }
        pump()
    }

    /// A revisão das senhas do cofre: a senha pode ter mudado com o Início fora da tela.
    func passwords(revision: Int) {
        defer { passwordRevision = revision }
        if let passwordRevision, passwordRevision != revision { retryRefused() }
    }

    /// Nome, grupo e lentes não contam: a imagem continua sendo da mesma câmera.
    private static func sameConnection(_ a: Camera, _ b: Camera) -> Bool {
        a.host == b.host && a.rtspPort == b.rtspPort && a.dvripPort == b.dvripPort && a.channel == b.channel
            && a.username == b.username && a.pathTemplate == b.pathTemplate && a.liveSource == b.liveSource
            && a.onvif == b.onvif
    }

    private func pump() {
        guard timer != nil else { return }
        for camera in ThumbnailQueue.next(cameras, state: items, running: Set(running.keys), now: now()) {
            requests += 1
            let number = requests
            let task = Task { [weak self, grab] in
                let result = await grab(camera)
                self?.finish(camera.id, number, result)
            }
            running[camera.id] = (number, task)
        }
    }

    private func finish(_ id: Camera.ID, _ number: Int, _ result: ThumbnailResult) {
        guard running[id]?.number == number else { return }
        running[id] = nil
        // Recusa de um pedido anterior à nova tentativa: nada é gravado e a câmera é pedida de novo na hora.
        if number <= retried {
            switch result {
            case .refused, .noPassword: return pump()
            case .image, .noAnswer: break
            }
        }
        var item = items[id] ?? Thumbnail()
        item.lastTry = now()
        switch result {
        case let .image(image):
            item.image = NSImage(cgImage: image, size: .zero)
            item.date = item.lastTry
            item.problem = nil
        case .noAnswer: item.problem = .noAnswer
        case .refused: item.problem = .refused
        case .noPassword: item.problem = .noPassword
        }
        items[id] = item
        pump()
    }
}
