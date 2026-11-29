import SwiftUI

/// Preferências do modo coluna (as câmeras empilhadas numa coluna estreita, na lateral da tela).
@MainActor
final class CompactSettings: ObservableObject {
    static let shared = CompactSettings()
    private let defaults = UserDefaults.standard

    /// Que câmeras mostrar: "all", "standalone" ou "group:Nome do NVR" (texto, para guardar nas preferências).
    @Published var source: String { didSet { defaults.set(source, forKey: "compact.source") } }
    /// Janela flutuando acima dos outros apps.
    @Published var alwaysOnTop: Bool { didSet { defaults.set(alwaysOnTop, forKey: "compact.alwaysOnTop") } }
    /// Encaixa todas as câmeras na altura da janela, sem rolar.
    @Published var fitHeight: Bool { didSet { defaults.set(fitHeight, forKey: "compact.fitHeight") } }
    /// Nome sempre visível nos quadros (senão só ao passar o mouse).
    @Published var showNames: Bool { didSet { defaults.set(showNames, forKey: "compact.showNames") } }
    /// O app estava no modo coluna quando foi fechado: reabre nele.
    var wasCompact: Bool {
        get { defaults.bool(forKey: "compact.was") }
        set { defaults.set(newValue, forKey: "compact.was") }
    }
    /// A abertura automática no modo coluna acontece uma vez por execução (não prende quem voltou ao app completo).
    var launchHandled = false

    private init() {
        source = defaults.string(forKey: "compact.source") ?? "all"
        alwaysOnTop = defaults.object(forKey: "compact.alwaysOnTop") as? Bool ?? true
        fitHeight = defaults.object(forKey: "compact.fitHeight") as? Bool ?? true
        showNames = defaults.bool(forKey: "compact.showNames")
    }

    /// Quadros da coluna. "Todas" segue a ordem da lista; os canais de NVR ligados a uma câmera avulsa ficam de
    /// fora porque são a mesma câmera física, que já aparece como avulsa. Câmeras com split viram dois quadros.
    func tiles(in store: CameraStore) -> [GridTile] {
        let cameras: [Camera]
        if source == "standalone" {
            cameras = store.standaloneCameras
        } else if source.hasPrefix("group:") {
            cameras = store.channels(in: String(source.dropFirst(6)))
        } else {
            cameras = store.topLevel.flatMap { item -> [Camera] in
                switch item {
                case let .camera(id): return store.cameras.filter { $0.id == id }
                case let .group(name): return store.channels(in: name).filter { $0.sameAs == nil }
                }
            }
        }
        return cameras.flatMap { camera in
            (camera.split?.parts ?? [.full]).map { GridTile(camera: camera, part: $0) }
        }
    }
}
