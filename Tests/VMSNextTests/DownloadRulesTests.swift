import Foundation
import Network
import Testing
@testable import VMSNext

struct DownloadRulesTests {
    private let portuguese = Locale(identifier: "pt_BR")
    private let mega = 1024 * 1024

    @Test func onlyDropsRetry() {
        for error in [DVRIPError.connection("x"), .closed, .timeout] {
            #expect(DownloadFailure(error).retries)
        }
        for error in [DVRIPError.authFailed, .noPassword, .unsupported, .device(103), .invalidResponse] {
            #expect(!DownloadFailure(error).retries)
        }
        #expect(!DownloadFailure(CocoaError(.fileWriteOutOfSpace)).retries)
        #expect(DownloadFailure.stalled.retries)
        #expect(DownloadFailure.cut.retries)
    }

    @Test func mapsEachError() {
        let lost = DVRIPError.connection("sem rota")
        #expect(DownloadFailure(lost) == .connection(lost.localizedDescription))
        #expect(DownloadFailure(DVRIPError.closed) == .cut)
        #expect(DownloadFailure(DVRIPError.authFailed) == .password)
        #expect(DownloadFailure(DVRIPError.noPassword) == .noPassword)
        #expect(DownloadFailure(DVRIPError.device(103)) == .refused(DVRIPError.device(103).localizedDescription))
        #expect(DownloadFailure(DVRIPError.unsupported) == .refused(DVRIPError.unsupported.localizedDescription))
        let full = CocoaError(.fileWriteOutOfSpace)
        #expect(DownloadFailure(full) == .disk(full.localizedDescription))
    }

    @Test func rawNetworkErrorsRetry() {
        #expect(DownloadFailure(NWError.posix(.ECONNREFUSED)).retries)
        #expect(DownloadFailure(POSIXError(.ECONNRESET)).retries)
        #expect(!DownloadFailure(POSIXError(.ENOSPC)).retries)
    }

    @Test func screenTextsStayTheSame() {
        #expect(DVRIPError.noPassword.localizedDescription == "Falha de conexão: defina a senha da câmera primeiro")
        #expect(DVRIPError.unsupported.localizedDescription == "Falha de conexão: câmera ONVIF: função só das câmeras Xiongmai")
        #expect(!DVRIPError.noPassword.isDisconnect)
        #expect(!DVRIPError.unsupported.isDisconnect)
        #expect(DownloadFailure.password.text == "Usuário ou senha incorretos")
        #expect(DownloadFailure.noPassword.text == "Senha da câmera não definida.")
        #expect(DownloadFailure.stalled.text == "O equipamento parou de enviar.")
        #expect(DownloadFailure.cut.text == "A conexão caiu antes do fim.")
        #expect(DownloadFailure.refused("não").text == "não")
    }

    @Test func waitsThenGivesUp() {
        var retry = DownloadRetry()
        let waits = (0..<6).map { _ in retry.next() }
        #expect(waits == [5, 15, 30, 60, 120, nil])
        #expect(retry.attempt == 5)
    }

    @Test func progressClearsAttempts() {
        var retry = DownloadRetry()
        _ = retry.next()
        _ = retry.next()
        retry.advanced()
        #expect(retry.attempt == 0)
        #expect(retry.next() == 5)
    }

    @Test func speedUsesLastSeconds() {
        var speed = DownloadSpeed()
        for second in 0...10 { speed.add(bytes: mega, at: Double(second)) }
        for second in 11...13 { speed.add(bytes: 4 * mega, at: Double(second)) }
        #expect(speed.perSecond(at: 13) == Double(4 * mega))
    }

    @Test func speedWaitsOneSecond() {
        var speed = DownloadSpeed()
        #expect(speed.perSecond(at: 100) == nil)
        speed.add(bytes: mega, at: 100)
        #expect(speed.perSecond(at: 100.9) == nil)
        speed.add(bytes: mega, at: 101)
        // O primeiro pedaço marca o começo da contagem: não entra na média.
        #expect(speed.perSecond(at: 101) == Double(mega))
    }

    @Test func speedDropsToZero() {
        var speed = DownloadSpeed()
        for second in 0...5 { speed.add(bytes: mega, at: Double(second)) }
        #expect(speed.perSecond(at: 8) == 0)
    }

    @Test func runningText() {
        let text = DownloadText.running(progress: 0.43, speed: 3.2 * Double(mega), remainingBytes: 80 * mega,
                                        locale: portuguese)
        #expect(text == "43% · 3,2 MB/s · falta 25 s")
        let english = DownloadText.running(progress: 0.43, speed: 3.2 * Double(mega), remainingBytes: 80 * mega,
                                           locale: Locale(identifier: "en_US"))
        #expect(english.contains("3.2 MB/s"))
    }

    @Test func runningTextWithoutSpeed() {
        #expect(DownloadText.running(progress: 0.43, speed: nil, remainingBytes: mega, locale: portuguese) == "43%")
        #expect(DownloadText.running(progress: 0.43, speed: 0, remainingBytes: mega, locale: portuguese)
                == "43% · 0 KB/s")
    }

    @Test func slowSpeedAndLongWaits() {
        func text(_ speed: Double, _ remaining: Int) -> String {
            DownloadText.running(progress: 0.5, speed: speed, remainingBytes: remaining, locale: portuguese)
        }
        #expect(text(512 * 1024, 90 * mega) == "50% · 512 KB/s · falta 3 min")
        #expect(text(Double(mega), 3900 * mega) == "50% · 1,0 MB/s · falta 1 h 5 min")
        #expect(text(12 * Double(mega), 12 * 3600 * mega) == "50% · 12 MB/s · falta 1 h")
    }

    @Test func neverShowsHundredBeforeEnd() {
        #expect(DownloadText.running(progress: 0.999, speed: nil, remainingBytes: 1) == "99%")
        #expect(DownloadText.running(progress: 1, speed: nil, remainingBytes: 0) == "99%")
        #expect(DownloadText.running(progress: 0.29, speed: nil, remainingBytes: 1) == "29%")
    }

    @Test func retryingText() {
        #expect(DownloadText.retrying(progress: 0.61, seconds: 15, attempt: 2)
                == "Caiu em 61%. Tenta de novo em 15 s (2 de 5)")
    }
}
