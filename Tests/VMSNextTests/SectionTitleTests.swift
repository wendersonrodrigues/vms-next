import Testing
@testable import VMSNext

@Suite("Título das seções das Configurações")
struct SectionTitleTests {
    @Test func oldNameLeavesTheTitle() {
        let mail = SectionTitle.split("E-mail de alarme (Email)")
        #expect(mail.name == "E-mail de alarme")
        #expect(mail.original == "Email")
    }

    @Test func sameOldNameIsNotRepeated() {
        let cloud = SectionTitle.split("Nuvem (Nuvem)")
        #expect(cloud.name == "Nuvem")
        #expect(cloud.original == nil)
    }

    @Test func plainTitleStays() {
        #expect(SectionTitle.split("Avançado").name == "Avançado")
        #expect(SectionTitle.split("Avançado").original == nil)
    }
}
