import SwiftUI
import Testing
@testable import VMSNext

/// Regras das caixas de Gravação, Fotos e Rede.
@MainActor
struct SettingsFormRulesTests {
    private let camera = Camera(name: "Teste", host: "192.0.2.10")

    /// A unidade vai dentro da caixa: cada uma precisa de nome por extenso para o ⓘ e o VoiceOver.
    @Test func preUnitsAreSpelledOut() {
        for kind in [ScheduleKind.recording, ScheduleKind.snapshot] {
            #expect(!kind.preUnit.hasPrefix(" "))
            #expect(UnitText.spelled(kind.preUnit, one: true) != kind.preUnit)
        }
    }

    @Test func portBoxesUseTheModelRange() {
        let model = NetworkModel(camera: camera)
        model.markLoaded()
        for port in [NetworkModel.portRange.lowerBound, NetworkModel.portRange.upperBound] {
            model.httpPort = port
            #expect(model.validationError == nil)
        }
        for port in [NetworkModel.portRange.lowerBound - 1, NetworkModel.portRange.upperBound + 1] {
            model.httpPort = port
            #expect(model.validationError != nil)
        }
    }

    @Test func intervalBoxUsesTheModelRange() {
        let model = SnapConfigModel(camera: camera)
        model.markLoaded()
        let range = SnapConfigModel.intervalRange
        for (seconds, valid) in [(range.lowerBound, true), (range.upperBound, true),
                                 (range.lowerBound - 1, false), (range.upperBound + 1, false)] {
            model.destinations[2].seconds = seconds
            #expect((model.validationError == nil) == valid)
        }
    }
}

@MainActor
@Suite struct AlertFormRulesTests {
    @Test func listIsCutTwoByTwo() {
        #expect(FieldPairs<Int, EmptyView>.rows([1, 2, 3]) == [[1, 2], [3]])
        #expect(FieldPairs<Int, EmptyView>.rows([1, 2]) == [[1, 2]])
        #expect(FieldPairs<Int, EmptyView>.rows([]) == [])
    }

    /// Informação comprida fica sozinha na linha, sem mudar a ordem das outras.
    @Test func wideItemsTakeAWholeRow() {
        let rows = FieldPairs<Int, EmptyView>.rows([1, 2, 3, 4, 5, 6], wide: { $0 == 4 })
        #expect(rows == [[1, 2], [3], [4], [5, 6]])
        #expect(FieldPairs<Int, EmptyView>.rows([1, 2], wide: { $0 == 1 }) == [[1], [2]])
    }

    @Test func longReadOnlyValuesAskForTheWholeRow() {
        #expect(!CompactInfo.isLong("2023-05-12 10:22:31"))
        #expect(CompactInfo.isLong("V5.00.R02.000529B2.10010.040600.0020000"))
    }

    /// Ação e tempo na mesma linha não podem ter a mesma identidade ("Tirar foto" já apareceu duas vezes).
    @Test func actionsAndDelaysKeepDistinctIdentities() {
        let items = AlertItem.list(actions: ["SnapEnable", "RecordEnable"], delays: ["SnapEnable"])
        #expect(items == [.action("SnapEnable"), .action("RecordEnable"), .delay("SnapEnable")])
        #expect(Set(items).count == 3)
    }

    @Test func faceUnitsGoInsideTheBox() {
        for spec in EventConfigView.numberSpecs.values { #expect(["", "%", "°", "px"].contains(spec.unit)) }
    }

    @Test func searchFindsOldAndNewDiskNames() {
        for name in ["Avisar com menos de", "Avisar com espaço livre abaixo de"] {
            #expect(SettingsSearch.find(name, in: [.abnormality]) == [.abnormality])
        }
    }
}
