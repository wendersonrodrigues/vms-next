import Foundation
import Testing
@testable import VMSNext

@Suite struct MosaicRulesTests {
    @Test func autoShapeFillsArea() {
        let one = MosaicRules.autoShape(count: 1, size: CGSize(width: 1600, height: 900))
        let four = MosaicRules.autoShape(count: 4, size: CGSize(width: 1600, height: 900))
        let tall = MosaicRules.autoShape(count: 3, size: CGSize(width: 400, height: 1200))
        let none = MosaicRules.autoShape(count: 0, size: CGSize(width: 1600, height: 900))
        #expect(one == (1, 1))
        #expect(four == (2, 2))
        #expect(tall == (1, 3))
        #expect(none == (1, 1))
    }

    @Test func pagesCount() {
        #expect(MosaicRules.pageCount(tiles: 20, cells: 9, arranged: false) == 3)
        #expect(MosaicRules.pageCount(tiles: 20, cells: 9, arranged: true) == 1)
        #expect(MosaicRules.pageCount(tiles: 20, cells: nil, arranged: false) == 1)
        #expect(MosaicRules.pageCount(tiles: 0, cells: 9, arranged: false) == 1)
        #expect(MosaicRules.pageCount(tiles: 9, cells: 9, arranged: false) == 1)
        #expect(MosaicRules.pageCount(tiles: 9, cells: 0, arranged: false) == 1)
    }

    @Test func wideShowsButtons() {
        #expect(!MosaicRules.isNarrow(width: 870, templates: 8, pages: 1))
    }

    @Test func narrowUsesMenu() {
        #expect(MosaicRules.isNarrow(width: 578, templates: 8, pages: 1))
        #expect(MosaicRules.isNarrow(width: 870, templates: 15, pages: 1))
        #expect(MosaicRules.isNarrow(width: 700, templates: 8, pages: 2))
    }

    @Test func wideTileShowsAll() {
        #expect(MosaicRules.actions(width: 400, hasPTZ: true, hasSound: true) == [.ptz, .photo, .record, .open, .sound])
    }

    @Test func mediumTileDropsPhotoFirst() {
        #expect(MosaicRules.actions(width: 200, hasPTZ: true, hasSound: true) == [.ptz, .open, .sound])
        #expect(MosaicRules.actions(width: 200, hasPTZ: false, hasSound: false) == [.photo, .record, .open])
    }

    @Test func smallTileKeepsEssentials() {
        #expect(MosaicRules.actions(width: 100, hasPTZ: true, hasSound: true) == [.open, .sound])
        #expect(MosaicRules.actions(width: 100, hasPTZ: false, hasSound: false) == [.open])
    }

    @Test func nameOnlyWhenPointedOrWithoutImage() {
        #expect(!MosaicRules.showsName(pointed: false, hasImage: true))
        #expect(MosaicRules.showsName(pointed: true, hasImage: true))
        #expect(MosaicRules.showsName(pointed: false, hasImage: false))
    }

    @Test func escapeDependsOnScreen() {
        #expect(MosaicRules.escape(fullscreen: false, single: true) == .backToGrid)
        #expect(MosaicRules.escape(fullscreen: false, single: false) == nil)
        #expect(MosaicRules.escape(fullscreen: true, single: true) == .exitFullscreen)
        #expect(MosaicRules.escape(fullscreen: true, single: false) == .exitFullscreen)
    }

    @Test func ptzToggles() {
        let a = UUID(), b = UUID()
        #expect(MosaicRules.openPTZ(current: nil, tapped: a, fullscreen: false) == a)
        #expect(MosaicRules.openPTZ(current: a, tapped: a, fullscreen: false) == nil)
        #expect(MosaicRules.openPTZ(current: a, tapped: b, fullscreen: false) == b)
    }

    /// Em tela cheia o painel está escondido: o botão sempre abre.
    @Test func ptzAlwaysOpensFromFullscreen() {
        let a = UUID()
        #expect(MosaicRules.openPTZ(current: a, tapped: a, fullscreen: true) == a)
        #expect(MosaicRules.openPTZ(current: nil, tapped: a, fullscreen: true) == a)
    }

    /// Os botões ficam sobre a imagem, não nas faixas vazias em volta dela.
    @Test func marginsSkipEmptyBands() {
        let video = CGSize(width: 1600, height: 900)
        #expect(MosaicRules.margins(size: CGSize(width: 800, height: 650), video: video, part: .full) == CGSize(width: 0, height: 100))
        #expect(MosaicRules.margins(size: CGSize(width: 1000, height: 450), video: video, part: .full) == CGSize(width: 100, height: 0))
        // Meia imagem: 1600 × 450.
        #expect(MosaicRules.margins(size: CGSize(width: 800, height: 325), video: video, part: .top) == CGSize(width: 0, height: 50))
        #expect(MosaicRules.margins(size: CGSize(width: 800, height: 650), video: nil, part: .full) == .zero)
        // Imagem estreita: nome e botões usam a largura toda do quadro.
        #expect(MosaicRules.margins(size: CGSize(width: 400, height: 90), video: video, part: .full).width == 0)
    }
}
