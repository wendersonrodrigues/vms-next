import Testing
@testable import VMSNext

@MainActor
@Suite struct SettingsSearchTests {
    private let all = SettingsCategory.allCases

    private func find(_ query: String) -> [SettingsCategory] { SettingsSearch.find(query, in: all) }

    @Test func emptyQueryKeepsEverythingInOrder() {
        #expect(find("") == all)
        #expect(find("   ") == all)
    }

    @Test func findsFieldNamesOldAndNew() {
        #expect(find("brilho").contains(.imageParams))
        #expect(find("AGC").contains(.exposure))
        #expect(find("dnc threshold").contains(.imageParams))
        #expect(find("mascara").contains(.network))
        #expect(find("mascara").contains(.overlay))
        #expect(find("VolumeIn").contains(.volume))
        #expect(find("xyz").isEmpty)
    }

    /// Só procura no que foi pedido: categoria que o equipamento não tem não aparece.
    @Test func searchesOnlyTheGivenCategories() {
        #expect(SettingsSearch.find("brilho", in: [.volume, .imageParams]) == [.imageParams])
    }

    @Test func everyCategoryHasFields() {
        let missing = all.filter { category in
            !SettingsSearch.words(category).contains { word in
                word != category.title && word != category.original && word != category.subtitle
            }
        }
        #expect(missing.isEmpty)
    }

    @Test func currentCategory() {
        let available: [SettingsCategory] = [.imageParams, .overlay]
        #expect(SettingsLayout.current(nil, available: available) == .imageParams)
        #expect(SettingsLayout.current(.overlay, available: available) == .overlay)
        #expect(SettingsLayout.current(.wifi, available: available) == .imageParams)
        #expect(SettingsLayout.current(.wifi, available: []) == nil)
    }

    /// Enquanto lê o equipamento, só espera quem pode não existir nele; o resto abre na hora.
    @Test func waitsForTheDeviceOnlyWhenNeeded() {
        let scope = SettingsScope.camera.categories
        #expect(SettingsLayout.shown(nil, in: scope, profile: nil) == .imageParams)
        #expect(SettingsLayout.shown(.overlay, in: scope, profile: nil) == .overlay)
        #expect(SettingsLayout.shown(.wifi, in: scope, profile: nil) == nil)
        #expect(SettingsLayout.shown(.alarmOutput, in: scope, profile: nil) == nil)
        // Fora do escopo não há o que esperar.
        #expect(SettingsLayout.shown(.channelMode, in: scope, profile: nil) == .imageParams)
        // Leitura que falhou devolve o perfil vazio: abre a escolhida.
        #expect(SettingsLayout.shown(.wifi, in: scope, profile: .empty) == .wifi)
        var profile = DeviceCapabilities.Profile.empty
        profile.functions = [:]
        #expect(SettingsLayout.shown(.wifi, in: scope, profile: profile) == .imageParams)
    }

    @Test func narrowWindowSqueezesList() {
        #expect(SettingsLayout.squeezesList(windowWidth: 979))
        #expect(!SettingsLayout.squeezesList(windowWidth: 980))
    }
}
