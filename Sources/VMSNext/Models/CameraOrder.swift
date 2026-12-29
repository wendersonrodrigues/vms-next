import SwiftUI

/// Nova ordem da lista de câmeras ao arrastar, sem tela.
enum CameraOrder {
    /// Reordena as câmeras avulsas (índices contados só entre elas); os canais de NVR ficam onde estão.
    static func movingStandalone(_ cameras: [Camera], from source: IndexSet, to destination: Int) -> [Camera] {
        var ordered = cameras.filter { $0.group == nil }
        ordered.move(fromOffsets: source, toOffset: destination)
        var next = ordered.makeIterator()
        return cameras.map { $0.group == nil ? (next.next() ?? $0) : $0 }
    }

    /// Reordena os NVRs (índices na ordem em que aparecem); os canais vão juntos.
    /// Cada NVR ocupa um lugar entre os itens da lista, e as avulsas mantêm os delas.
    static func movingGroups(_ cameras: [Camera], from source: IndexSet, to destination: Int) -> [Camera] {
        var seen = Set<String>()
        // Um item por avulsa e um por NVR (na primeira câmera dele).
        let items = cameras.filter { $0.group.map { seen.insert($0).inserted } ?? true }
        var ordered = items.compactMap(\.group)
        ordered.move(fromOffsets: source, toOffset: destination)
        var next = ordered.makeIterator()
        return items.flatMap { item -> [Camera] in
            guard item.group != nil, let group = next.next() else { return [item] }
            return cameras.filter { $0.group == group }
        }
    }
}
