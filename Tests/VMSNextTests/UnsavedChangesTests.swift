import Testing
@testable import VMSNext

/// Rascunho de mentira: não fala com equipamento nenhum.
@MainActor private final class FakeDraft: SettingsDraft {
    let camera: Camera
    var busy = false
    var error: String?
    var notice: String?
    var hasChanges = true
    var blockReason: String?
    var savePrompt: SavePrompt?
    var importantNotice: String?
    var configNames: Set<String>
    var diagnosticText: String?
    /// Erro que o próximo save() deixa.
    var failure: String?
    /// Segura o save() no meio até virar false.
    var holdsSave = false
    private(set) var saves = 0

    init(host: String = "192.0.2.10", channel: Int = 1, configs: Set<String> = ["NetWork.NetCommon"]) {
        camera = Camera(name: "Frente", host: host, channel: channel)
        configNames = configs
    }

    func load() async {}

    func save() async {
        saves += 1
        busy = true
        while holdsSave { try? await Task.sleep(for: .milliseconds(5)) }
        error = failure
        if failure == nil { hasChanges = false }
        busy = false
    }

    func diagnostic() async -> String { "" }

    func key(_ category: SettingsCategory = .network) -> SettingsKey {
        SettingsKey(self, category: category)
    }
}

@MainActor @Suite struct UnsavedChangesTests {
    private let title = "Rede de Frente"
    private let otherScreen = UnsavedChanges.otherScreen

    /// Espera a condição (com folga grande, para o Mac carregado) em vez de um tempo fixo.
    private func until(_ condition: () -> Bool) async {
        for _ in 0 ..< 2000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    private func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    @Test func noChangeNoNotice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.hasChanges = false
        await unsaved.left(draft, key: draft.key(), title: title)
        #expect(unsaved.pending == nil)
        #expect(unsaved.message == nil)
    }

    @Test func leavingWithChangeShows() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        #expect(unsaved.pending?.title == title)
        #expect(unsaved.phase == .waiting)
        #expect(unsaved.message?.hasPrefix(title) == true)
    }

    @Test func leavingWhileSaving() async {
        let unsaved = UnsavedChanges()
        let saved = FakeDraft()
        saved.busy = true
        let task = Task { await unsaved.left(saved, key: saved.key(), title: title) }
        await pause(150)
        #expect(unsaved.pending == nil)
        saved.hasChanges = false
        saved.busy = false
        await task.value
        #expect(unsaved.pending == nil)

        let failed = FakeDraft()
        failed.busy = true
        let second = Task { await unsaved.left(failed, key: failed.key(), title: title) }
        await pause(150)
        failed.error = "sem resposta"
        failed.busy = false
        await second.value
        #expect(unsaved.phase == .failed("sem resposta"))
    }

    @Test func leavingWhileSavingAsksRestartInTheNotice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.busy = true
        let task = Task { await unsaved.left(draft, key: draft.key(), title: title) }
        await pause(150)
        draft.hasChanges = false
        draft.importantNotice = "reinicie"
        draft.busy = false
        await task.value
        #expect(unsaved.phase == .saved("reinicie"))
    }

    @Test func sameScreenSavedRemovesNotice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.saved(draft.key(), configs: draft.configNames)
        #expect(unsaved.pending == nil)
    }

    @Test func otherScreenSavedKeepsNotice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.saved(draft.key(.disk), configs: ["General.General"])
        #expect(unsaved.pending != nil)
        #expect(unsaved.phase == .waiting)
    }

    @Test func sameConfigFromOtherScreenBlocks() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.saved(draft.key(.dateTime), configs: ["General.General", "NetWork.NetCommon"])
        #expect(unsaved.phase == .blocked(otherScreen))
        await unsaved.saveNow()
        #expect(draft.saves == 0)
    }

    @Test func sameConfigOnOtherDeviceKeepsNotice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        let other = FakeDraft(host: "192.0.2.11")
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.saved(other.key(.dateTime), configs: ["NetWork.NetCommon"])
        #expect(unsaved.phase == .waiting)
    }

    @Test func leftAfterOtherScreenSavedWhileWaitingIsBlocked() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.busy = true
        let task = Task { await unsaved.left(draft, key: draft.key(), title: title) }
        await pause(150)
        unsaved.saved(draft.key(.dateTime), configs: ["NetWork.NetCommon"])
        draft.busy = false
        await task.value
        #expect(unsaved.phase == .blocked(otherScreen))
    }

    @Test func staleScreenIsBlocked() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title, stale: true)
        #expect(unsaved.phase == .blocked(otherScreen))
    }

    @Test func invalidIsBlocked() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.blockReason = "Porta HTTP inválida"
        await unsaved.left(draft, key: draft.key(), title: title)
        #expect(unsaved.phase == .blocked("Porta HTTP inválida"))
        await unsaved.saveNow()
        #expect(draft.saves == 0)
    }

    @Test func saveNowChecksBlockReasonAgain() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        draft.blockReason = "inválido"
        await unsaved.saveNow()
        #expect(unsaved.phase == .blocked("inválido"))
        #expect(draft.saves == 0)
    }

    @Test func failureKeepsDraft() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.failure = "sem resposta"
        await unsaved.left(draft, key: draft.key(), title: title)
        await unsaved.saveNow()
        #expect(unsaved.phase == .failed("sem resposta"))
        #expect(unsaved.written == nil)
        draft.failure = nil
        await unsaved.saveNow()
        #expect(draft.saves == 2)
        #expect(unsaved.phase == .saved(UnsavedChanges.savedText))
    }

    @Test func saveNowAsksToReload() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        await unsaved.saveNow()
        #expect(unsaved.written?.endpoint == draft.key().endpoint)
        #expect(unsaved.written?.configs == draft.configNames)
        #expect(unsaved.written?.affects(endpoint: draft.key().endpoint, configs: ["NetWork.NetCommon", "X"]) == true)
        #expect(unsaved.written?.affects(endpoint: draft.key().endpoint, configs: ["X"]) == false)
        #expect(unsaved.written?.affects(endpoint: "192.0.2.11:34567", configs: draft.configNames) == false)
    }

    @Test func saveNowNeverSavesTwice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.holdsSave = true
        await unsaved.left(draft, key: draft.key(), title: title)
        let first = Task { await unsaved.saveNow() }
        await until { unsaved.phase == .saving }
        await unsaved.saveNow()
        draft.holdsSave = false
        await first.value
        #expect(draft.saves == 1)
    }

    @Test func oldResultNeverTouchesNewNotice() async {
        let unsaved = UnsavedChanges()
        let old = FakeDraft(configs: ["A"])
        old.holdsSave = true
        old.failure = "sem resposta"
        await unsaved.left(old, key: old.key(), title: title)
        let task = Task { await unsaved.saveNow() }
        await until { old.saves == 1 }
        let new = FakeDraft(channel: 2, configs: ["B"])
        await unsaved.left(new, key: new.key(), title: "outro")
        old.holdsSave = false
        await task.value
        #expect(unsaved.pending?.title == "outro")
        #expect(unsaved.phase == .waiting)
    }

    @Test func oldSuccessBlocksNewNoticeWithSameConfig() async {
        let unsaved = UnsavedChanges()
        let old = FakeDraft()
        old.holdsSave = true
        await unsaved.left(old, key: old.key(), title: title)
        let task = Task { await unsaved.saveNow() }
        await until { old.saves == 1 }
        let new = FakeDraft()
        await unsaved.left(new, key: new.key(.dateTime), title: "outro")
        old.holdsSave = false
        await task.value
        #expect(unsaved.phase == .blocked(otherScreen))
    }

    @Test func newNoticeReplacesOld() async {
        let unsaved = UnsavedChanges()
        let first = FakeDraft()
        let second = FakeDraft(channel: 2)
        await unsaved.left(first, key: first.key(), title: "um")
        await unsaved.left(second, key: second.key(), title: "dois")
        #expect(unsaved.pending?.title == "dois")
        #expect(unsaved.pending?.draft === second)
    }

    @Test func slowOlderLeaveDoesNotReplaceNewer() async {
        let unsaved = UnsavedChanges()
        let slow = FakeDraft()
        slow.busy = true
        let task = Task { await unsaved.left(slow, key: slow.key(), title: "um") }
        await pause(150)
        let quick = FakeDraft(channel: 2)
        await unsaved.left(quick, key: quick.key(), title: "dois")
        slow.busy = false
        await task.value
        #expect(unsaved.pending?.title == "dois")
    }

    @Test func expires() async {
        let unsaved = UnsavedChanges(duration: .milliseconds(50))
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        await until { unsaved.pending == nil }
    }

    @Test func successLeavesSoon() async {
        let unsaved = UnsavedChanges(savedDuration: .milliseconds(50))
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        await unsaved.saveNow()
        await until { unsaved.pending == nil }
    }

    @Test func restartMessageReplacesSavedText() async {
        let unsaved = UnsavedChanges(savedDuration: .milliseconds(20))
        let draft = FakeDraft()
        draft.importantNotice = "reinicie"
        await unsaved.left(draft, key: draft.key(), title: title)
        await unsaved.saveNow()
        await pause(200)
        #expect(unsaved.phase == .saved("reinicie"))
        #expect(unsaved.pending != nil)
    }

    @Test func clockStopsWhileSaving() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.holdsSave = true
        draft.failure = "sem resposta"
        await unsaved.left(draft, key: draft.key(), title: title)
        #expect(unsaved.deadline != nil)
        let task = Task { await unsaved.saveNow() }
        await until { unsaved.phase == .saving }
        #expect(unsaved.deadline == nil)
        draft.holdsSave = false
        await task.value
        #expect(unsaved.deadline != nil)
    }

    @Test func clockStopsWhileConfirming() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.hold()
        #expect(unsaved.deadline == nil)
        unsaved.release()
        #expect(unsaved.deadline != nil)
    }

    /// A falha recomeça o minuto.
    @Test func failureRestartsTheClock() async throws {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.failure = "sem resposta"
        await unsaved.left(draft, key: draft.key(), title: title)
        let first = try #require(unsaved.deadline)
        await unsaved.saveNow()
        #expect(unsaved.phase == .failed("sem resposta"))
        #expect(try #require(unsaved.deadline) > first)
    }

    // MARK: - Gravações fora do rodapé

    @Test func outsideWriteBlocksEvenTheSameScreen() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.changed(endpoint: draft.key().endpoint, configs: ["NetWork.NetCommon"])
        #expect(unsaved.phase == .blocked(otherScreen))
        await unsaved.saveNow()
        #expect(draft.saves == 0)
    }

    @Test func outsideWriteOfAnythingBlocks() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.changed(endpoint: draft.key().endpoint, configs: nil)
        #expect(unsaved.phase == .blocked(otherScreen))
    }

    @Test func outsideWriteElsewhereKeepsNotice() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.changed(endpoint: "192.0.2.11:34567", configs: nil)
        unsaved.changed(endpoint: draft.key().endpoint, configs: ["General.General"])
        #expect(unsaved.phase == .waiting)
    }

    @Test func outsideWriteWhileSavingBlocksAfterFailure() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.holdsSave = true
        draft.failure = "sem resposta"
        await unsaved.left(draft, key: draft.key(), title: title)
        let task = Task { await unsaved.saveNow() }
        await until { draft.saves == 1 }
        unsaved.changed(endpoint: draft.key().endpoint, configs: nil)
        draft.holdsSave = false
        await task.value
        #expect(unsaved.phase == .blocked(otherScreen))
    }

    @Test func outsideWriteWhileLeavingBlocks() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        draft.busy = true
        let task = Task { await unsaved.left(draft, key: draft.key(), title: title) }
        await pause(150)
        unsaved.changed(endpoint: draft.key().endpoint, configs: nil)
        draft.busy = false
        await task.value
        #expect(unsaved.phase == .blocked(otherScreen))
    }

    @Test func networkHasNoImportantNoticeWithoutSaving() async {
        let model = NetworkModel(camera: Camera(name: "Frente", host: "192.0.2.10"))
        model.markLoaded()
        #expect(model.importantNotice == nil)
        model.ip = "192.0.2.50"
        model.httpPort = 0
        // Valor inválido: volta antes de falar com o equipamento.
        await model.save()
        #expect(model.importantNotice == nil)
    }

    @Test func dismissRemoves() async {
        let unsaved = UnsavedChanges()
        let draft = FakeDraft()
        await unsaved.left(draft, key: draft.key(), title: title)
        unsaved.dismiss()
        #expect(unsaved.pending == nil)
    }

    @Test func channelsHaveDifferentKeys() {
        #expect(FakeDraft(channel: 2).key() != FakeDraft(channel: 3).key())
    }

    @Test func allChannelsKeyIsNotChannelOne() {
        let camera = Camera(name: "NVR", host: "192.0.2.20")
        let all = EventConfigModel(camera: camera, screen: .videoLoss, allChannels: true)
        let one = EventConfigModel(camera: camera, screen: .videoLoss, allChannels: false)
        #expect(SettingsKey(all, category: .videoLoss).channel == 0)
        #expect(SettingsKey(one, category: .videoLoss).channel == 1)
        all.markLoaded()
        #expect(all.configNames.isSuperset(of: ["Teste.[0]", "Teste.[1]", "Teste.[2]"]))
    }

    @Test func screensThatShareAConfig() {
        let camera = Camera(name: "Frente", host: "192.0.2.10")
        let disk = DiskModel(camera: camera)
        let time = DateTimeModel(camera: camera)
        let network = NetworkModel(camera: camera)
        let wifi = WiFiModel(camera: camera)
        #expect(!disk.configNames.isDisjoint(with: time.configNames))
        #expect(!network.configNames.isDisjoint(with: time.configNames))
        #expect(!network.configNames.isDisjoint(with: wifi.configNames))
        let image = CameraParamsModel(camera: camera)
        let exposure = ConfigFormModel(camera: camera, spec: ConfigFormSpecs.exposure(camera: camera))
        #expect(!image.configNames.isDisjoint(with: exposure.configNames))
    }
}
