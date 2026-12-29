import SwiftUI
import Testing
@testable import VMSNext

@Suite struct ViewModeTests {
    @Test func screensWithCameraList() {
        // Fora do #expect: o macro não aceita o key path dentro de allSatisfy/contains.
        let withList = [ViewMode.live, .recordings, .events, .settings].allSatisfy(\.usesCameraList)
        let others = [ViewMode.home, .devices, .preferences].contains(where: \.usesCameraList)
        #expect(withList)
        #expect(!others)
    }

    @Test func hiddenListStaysHidden() {
        #expect(ContentUIState.visibility(mode: .live, listHidden: false) == .all)
        #expect(ContentUIState.visibility(mode: .live, listHidden: true) == .detailOnly)
        #expect(ContentUIState.visibility(mode: .home, listHidden: false) == .detailOnly)
    }

    @Test func fullscreenHidesTheList() {
        #expect(ContentUIState.visibility(mode: .recordings, listHidden: false, videoFullscreen: true) == .detailOnly)
        #expect(ContentUIState.visibility(mode: .recordings, listHidden: false, videoFullscreen: false) == .all)
    }

    @Test func squeezedListIsHidden() {
        let listHidden = false
        #expect(ContentUIState.visibility(mode: .recordings, listHidden: listHidden, listSqueezed: true) == .detailOnly)
        #expect(ContentUIState.visibility(mode: .recordings, listHidden: listHidden, listSqueezed: false) == .all)
    }

    /// Janela estreita em Configurações: a lista se recolhe até a pessoa pedir ou não haver equipamento escolhido.
    @Test func narrowSettingsSqueezesTheList() {
        func squeezed(_ mode: ViewMode = .settings, width: CGFloat = 979, hasChoice: Bool = true, requested: Bool = false) -> Bool {
            ContentUIState.squeezesList(mode: mode, windowWidth: width, filesOpen: false,
                                        hasChoice: hasChoice, listRequested: requested)
        }
        #expect(squeezed())
        #expect(!squeezed(width: 980))
        #expect(!squeezed(requested: true))
        #expect(!squeezed(hasChoice: false))
        #expect(!squeezed(.live))
    }

    @Test func recordingsKeepTheirOwnRule() {
        func squeezed(width: CGFloat, filesOpen: Bool) -> Bool {
            ContentUIState.squeezesList(mode: .recordings, windowWidth: width, filesOpen: filesOpen,
                                        hasChoice: true, listRequested: false)
        }
        #expect(squeezed(width: 1230, filesOpen: true))
        #expect(!squeezed(width: 1231, filesOpen: true))
        #expect(!squeezed(width: 900, filesOpen: false))
    }

    /// Pedir a lista na janela estreita a mostra mesmo para quem a deixa escondida.
    @Test func requestedListShowsEvenWhenHidden() {
        #expect(ContentUIState.visibility(mode: .settings, listHidden: true, listRequested: true) == .all)
        #expect(ContentUIState.visibility(mode: .settings, listHidden: true) == .detailOnly)
    }
}
