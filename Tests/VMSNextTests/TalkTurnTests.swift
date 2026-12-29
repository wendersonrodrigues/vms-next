import Testing
@testable import VMSNext

@Suite struct TalkTurnTests {
    @Test func requestIsCurrentUntilStopped() {
        var turn = TalkTurn()
        let request = turn.begin()
        #expect(turn.isCurrent(request))
        _ = turn.end()
        #expect(!turn.isCurrent(request))
    }

    @Test func newRequestTakesTheTurn() {
        var turn = TalkTurn()
        let first = turn.begin()
        _ = turn.end()
        let second = turn.begin()
        #expect(!turn.isCurrent(first))
        #expect(turn.isCurrent(second))
    }

    /// Mesmo sem um `end()` no meio, só o último pedido vale.
    @Test func onlyTheLastRequestIsCurrent() {
        var turn = TalkTurn()
        let first = turn.begin()
        let second = turn.begin()
        #expect(!turn.isCurrent(first))
        #expect(turn.isCurrent(second))
    }

    @Test func cameraIsToldToStopOnlyAfterStart() {
        var turn = TalkTurn()
        _ = turn.begin()
        let beforeStart = turn.end()
        #expect(!beforeStart)

        _ = turn.begin()
        turn.startSent()
        let afterStart = turn.end()
        #expect(afterStart)
    }

    @Test func cameraIsToldToStopOnlyOnce() {
        var turn = TalkTurn()
        _ = turn.begin()
        turn.startSent()
        let first = turn.end()
        let second = turn.end()
        #expect(first)
        #expect(!second)
    }

    /// O "Start" de uma conversa encerrada não conta para a seguinte.
    @Test func startOfOldConversationDoesNotCountForTheNext() {
        var turn = TalkTurn()
        _ = turn.begin()
        turn.startSent()
        _ = turn.end()
        _ = turn.begin()
        let stopNeeded = turn.end()
        #expect(!stopNeeded)
    }
}
