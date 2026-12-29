import Foundation
import Testing
@testable import VMSNext

private func camera(_ name: String, group: String? = nil) -> Camera {
    Camera(name: name, host: "192.0.2.10", group: group)
}

/// A, B, NVR1 (c1, c2), C, NVR2 (d1).
private let cameras = [
    camera("A"), camera("B"), camera("c1", group: "NVR1"), camera("c2", group: "NVR1"),
    camera("C"), camera("d1", group: "NVR2"),
]

/// NVR1 com os canais espalhados na lista.
private let scattered = [camera("c1", group: "NVR1"), camera("A"), camera("d1", group: "NVR2"), camera("c2", group: "NVR1"), camera("B")]

private func node(_ title: String, children: [SidebarNode]? = nil) -> SidebarNode {
    SidebarNode(id: .group(title), title: title, icon: "video", children: children)
}

private let half = node("Portão")
private let split = node("Entrada", children: [half, node("Rua")])
private let tree = [node("NVR1", children: [node("c1"), node("c2")]), split]

@Suite struct CameraListTests {
    @Test func movingStandaloneKeepsRecorders() {
        let moved = CameraOrder.movingStandalone(cameras, from: [2], to: 0)
        #expect(moved.map(\.name) == ["C", "A", "c1", "c2", "B", "d1"])
        // Com canais espalhados, eles ficam onde estavam.
        let other = CameraOrder.movingStandalone(scattered, from: [1], to: 0)
        #expect(other.map(\.name) == ["c1", "B", "d1", "c2", "A"])
    }

    @Test func movingGroupsCarriesChannels() {
        let moved = CameraOrder.movingGroups(cameras, from: [1], to: 0)
        #expect(moved.map(\.name) == ["A", "B", "d1", "C", "c1", "c2"])
        // Canais espalhados se juntam, sem perder nem repetir câmera.
        let other = CameraOrder.movingGroups(scattered, from: [1], to: 0)
        #expect(other.map(\.name) == ["d1", "A", "c1", "c2", "B"])
    }

    @Test func searchIgnoresAccentsAndCase() {
        let list = [node("Portão"), node("Sala")]
        #expect(CameraListFilter.nodes(list, matching: "portao") == [list[0]])
        #expect(CameraListFilter.nodes(list, matching: "  PORTÃO ") == [list[0]])
    }

    @Test func matchingParentKeepsChildren() {
        #expect(CameraListFilter.nodes(tree, matching: "nvr1") == [tree[0]])
    }

    @Test func matchingChildKeepsOnlyIt() {
        #expect(CameraListFilter.nodes(tree, matching: "c2") == [node("NVR1", children: [node("c2")])])
        // Metade de um canal dividido, dois níveis abaixo do NVR.
        let deep = [node("NVR", children: [split, node("Sala")])]
        #expect(CameraListFilter.nodes(deep, matching: "portao")
            == [node("NVR", children: [node("Entrada", children: [half])])])
    }

    @Test func blankQueryIsInactive() {
        #expect(!CameraListFilter.isActive("  "))
        #expect(CameraListFilter.isActive(" a "))
        #expect(CameraListFilter.nodes(tree, matching: "  ") == tree)
    }

    @Test func noMatchIsEmpty() {
        #expect(CameraListFilter.nodes(tree, matching: "garagem").isEmpty)
    }
}
