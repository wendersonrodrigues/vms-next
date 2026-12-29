import Testing
@testable import VMSNext

@Suite struct ChangeTrackerTests {
    @Test func untouchedHasNoChanges() {
        var tracker = ChangeTracker()
        tracker.mark(["a": 1, "b": "x"])
        #expect(!tracker.differs(["a": 1, "b": "x"]))
    }

    @Test func changeAndUndo() {
        var tracker = ChangeTracker()
        tracker.mark(["a": 1])
        #expect(tracker.differs(["a": 2]))
        #expect(!tracker.differs(["a": 1]))
    }

    @Test func clearedNeverDiffers() {
        var tracker = ChangeTracker()
        #expect(!tracker.differs(["a": 1]))
        tracker.mark(["a": 1])
        tracker.clear()
        #expect(!tracker.differs(["a": 2]))
    }

    @Test func partialMark() {
        var tracker = ChangeTracker()
        tracker.mark(["a": 1, "b": 1])
        tracker.mark(["a": 2])
        #expect(!tracker.differs(["a": 2]))
        #expect(tracker.differs(["a": 2, "b": 2]))
    }

    @Test func newKeyIsAChange() {
        var tracker = ChangeTracker()
        #expect(!tracker.differs(["b": 1]))
        tracker.mark(["a": 1])
        #expect(tracker.differs(["a": 1, "b": 1]))
    }
}

/// Nenhum teste chama load(), save() nem diagnostic(): eles falariam com a rede.
@MainActor @Suite struct SettingsDraftModelTests {
    private let camera = Camera(name: "Frente", host: "192.0.2.10")

    @Test func nothingLoadedHasNoChanges() {
        let model = DiskModel(camera: camera)
        model.overwrite = false
        #expect(!model.hasChanges)
        #expect(!model.canSave)
    }

    @Test func disk() {
        let model = DiskModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.overwrite = false
        #expect(model.hasChanges)
        #expect(model.canSave)
        #expect(model.savePrompt == nil)
        model.overwrite = true
        #expect(!model.hasChanges)
    }

    @Test func networkAddressAsksFirst() {
        let model = NetworkModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        #expect(model.savePrompt == nil)
        model.dhcp = true
        #expect(model.hasChanges)
        #expect(model.canSave)
        #expect(model.savePrompt?.button == "Mudar endereço")
        #expect(model.savePrompt?.destructive == true)
        model.dhcp = false
        #expect(!model.hasChanges)
    }

    @Test func networkPortDoesNotAsk() {
        let model = NetworkModel(camera: camera)
        model.markLoaded()
        model.httpPort = 8080
        #expect(model.hasChanges)
        #expect(model.savePrompt == nil)
    }

    @Test func networkInvalidAddressBlocks() {
        let model = NetworkModel(camera: camera)
        model.markLoaded()
        #expect(model.blockReason == nil)
        model.ip = "192.0.2"
        #expect(model.blockReason == "IP inválido: 192.0.2")
    }

    @Test func networkEmptyDNSIsTheSameAsZero() {
        let model = NetworkModel(camera: camera)
        model.markLoaded()
        model.dns1 = "0.0.0.0"
        #expect(!model.hasChanges)
    }

    @Test func timeZoneAsksFirst() {
        let model = DateTimeModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.timeZoneMinutes = -240
        #expect(model.hasChanges)
        #expect(model.canSave)
        #expect(model.savePrompt?.button == "Trocar o fuso")
        #expect(model.savePrompt?.destructive == false)
        #expect(model.savePrompt?.title.contains("UTC−04:00") == true)
        model.timeZoneMinutes = -180
        #expect(!model.hasChanges)
        #expect(model.savePrompt == nil)
    }

    @Test func trailingSpaceIsNotAChange() {
        let model = DateTimeModel(camera: camera)
        model.markLoaded()
        model.hostName = (model.hostName ?? "") + " "
        model.ntpServer += " "
        #expect(!model.hasChanges)
        model.ntpServer = "a.ntp.br"
        #expect(model.hasChanges)
    }

    @Test func alarmOutput() {
        let model = AlarmOutputModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.outputs[0].mode = "MANUAL"
        #expect(model.hasChanges)
        #expect(model.canSave)
        model.outputs[0].mode = "AUTO"
        #expect(!model.hasChanges)
        model.outputs[0].isOn.toggle()
        #expect(model.hasChanges)
    }

    @Test func maintenance() {
        let model = MaintenanceModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.rebootDay = "Sunday"
        #expect(model.hasChanges)
        #expect(model.canSave)
        model.rebootDay = "Never"
        #expect(!model.hasChanges)
    }

    @Test func cameraParams() {
        let model = CameraParamsModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        #expect(!model.canSave)
        model.brightness = 50.4
        #expect(!model.hasChanges)
        model.brightness = 60
        #expect(model.hasChanges)
        #expect(model.canSave)
        model.brightness = 50
        model.dayNight = 1
        #expect(model.hasChanges)
        model.dayNight = 0
        #expect(!model.hasChanges)
    }

    @Test func overlayMask() {
        let model = OverlayModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        let original = model.masks[0]
        model.masks[0].origin.x += 0.1
        #expect(model.hasChanges)
        #expect(model.canSave)
        model.masks[0] = original
        #expect(!model.hasChanges)
    }

    @Test func overlayNameAndExtraText() {
        let model = OverlayModel(camera: camera)
        model.markLoaded()
        model.channelName = "Canal "
        #expect(!model.hasChanges)
        model.channelName = "Fundos"
        #expect(model.hasChanges)
        model.channelName = "Canal"
        #expect(!model.hasChanges)
        model.extraLines[1] = "outra"
        #expect(model.hasChanges)
    }

    @Test func recordingSchedule() {
        let model = RecordingConfigModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.slots[2][10] = 1
        #expect(model.hasChanges)
        #expect(model.canSave)
        #expect(model.blockReason == nil)
        model.slots[2][10] = 0
        #expect(!model.hasChanges)
    }

    @Test func snapHiddenFieldsDoNotCount() {
        let model = SnapConfigModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.addTrigger()
        #expect(!model.hasChanges)
        model.destinations[0].seconds += 1 // destino desligado: grava 0
        #expect(!model.hasChanges)
        model.destinations[2].seconds += 1
        #expect(model.hasChanges)
        #expect(model.canSave)
        model.snapType = 2
        #expect(model.hasChanges)
    }

    @Test func smartAlertSchedule() {
        let model = SmartAlertModel(camera: camera)
        model.markLoaded()
        #expect(!model.hasChanges)
        model.period[1][4] = 1
        #expect(model.hasChanges)
        #expect(model.canSave)
    }

    @Test func smartAlertRuleSaveKeepsMotionChange() {
        let model = SmartAlertModel(camera: camera)
        model.markLoaded()
        model.humanEnabled.toggle()
        model.markHumanSaved()
        #expect(!model.hasChanges)
        model.motionLevel = 5
        model.humanEnabled.toggle()
        model.markHumanSaved()
        #expect(model.hasChanges)
        model.motionLevel = 3
        #expect(!model.hasChanges)
    }

    @Test func eventAllChannelsUntouched() {
        let model = EventConfigModel(camera: camera, screen: .videoLoss, allChannels: true)
        model.markLoaded()
        #expect(!model.hasChanges)
        #expect(model.canSave)
        #expect(model.saveHint == "Salvar copia este ajuste para todos os canais")
        model.selectChannel(1)
        #expect(!model.hasChanges)
        #expect(!model.canSave)
        #expect(model.saveHint == nil)
    }

    @Test func eventVisitedChannelStillCounts() {
        let model = EventConfigModel(camera: camera, screen: .videoLoss, allChannels: true)
        model.markLoaded()
        model.selectChannel(1)
        model.entries[0].enabled.toggle()
        model.selectChannel(2)
        #expect(model.hasChanges)
        #expect(model.canSave)
        // "Todos" copia o ajuste mostrado por cima: a mudança do canal não conta ali.
        model.selectChannel(nil)
        #expect(!model.hasChanges)
        model.entries[0].enabled.toggle()
        #expect(model.hasChanges)
        #expect(model.saveHint == nil)
    }

    @Test func eventSingleCamera() {
        let model = EventConfigModel(camera: camera, screen: .videoLoss)
        model.markLoaded()
        #expect(!model.hasChanges)
        #expect(!model.canSave)
        model.entries[0].enabled.toggle()
        #expect(model.hasChanges)
        model.entries[0].enabled.toggle()
        #expect(!model.hasChanges)
    }

    @Test func allChannelsKeepsFaceFields() throws {
        let definition = EventScreen.face.definitions[0]
        func entry(_ channel: Int, _ config: [String: Any]) throws -> EventConfigModel.Entry {
            try #require(EventConfigModel.entry(definition, name: "Detect.FaceDetection.[\(channel)]", raw: config, channelCount: 2))
        }
        let area: [String: Any] = ["X1": 0, "Y1": 0, "X2": 8191, "Y2": 8191]
        var shown = try entry(0, ["Enable": true, "FaceMinWid": 400, "FaceDetectArea": area])
        shown.face?.minWidth = 800
        shown.face?.area?["X1"] = 100
        let other = try entry(1, ["Enable": false, "FaceMinWid": 400, "FaceDetectArea": area])
        let copy = EventConfigModel.copy(shown, to: other)
        #expect(copy.name == other.name)
        let written = try #require(EventConfigModel.merge(copy, into: copy.raw) as? [String: Any])
        #expect(written["FaceMinWid"] as? Int == 800)
        #expect((written["FaceDetectArea"] as? [String: Any])?["X1"] as? Int == 100)
        #expect(written["Enable"] as? Bool == true)

        let plain = try entry(1, ["Enable": false])
        let plainCopy = EventConfigModel.copy(shown, to: plain)
        #expect(plainCopy.face == nil)
        let plainWritten = try #require(EventConfigModel.merge(plainCopy, into: plainCopy.raw) as? [String: Any])
        #expect(plainWritten["FaceMinWid"] == nil)
        #expect(plainWritten["FaceDetectArea"] == nil)
    }

    @Test func formatTypeIsNotTranslated() {
        #expect(DiskModel.dataType == "Data")
    }
}
