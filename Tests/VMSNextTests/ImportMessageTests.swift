import Testing
@testable import VMSNext

/// O que fica na tela depois de importar uma cópia e reler o equipamento.
@Suite struct ImportMessageTests {
    @Test func withoutRefusal() {
        let message = MaintenanceModel.afterImport(applied: 12, failed: [], loadError: nil)
        #expect(message.notice == "12 configurações restauradas.")
        #expect(message.error == nil)
    }

    @Test func refusal() {
        let message = MaintenanceModel.afterImport(applied: 12, failed: ["Camera.Param"], loadError: nil)
        #expect(message.notice == "12 configurações restauradas.")
        #expect(message.error == "O equipamento recusou: Camera.Param.")
    }

    @Test func refusalAndLoadError() {
        let message = MaintenanceModel.afterImport(applied: 12, failed: ["Camera.Param"], loadError: "Sem conexão")
        #expect(message.error == "O equipamento recusou: Camera.Param.\nSem conexão")
    }

    @Test func onlyLoadError() {
        let message = MaintenanceModel.afterImport(applied: 12, failed: [], loadError: "Sem conexão")
        #expect(message.notice == "12 configurações restauradas.")
        #expect(message.error == "Sem conexão")
    }
}
