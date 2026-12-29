/// Diz qual pedido de conversa ainda vale. Abrir a conversa passa por várias esperas (permissão do microfone, login,
/// comandos) e, no meio delas, a pessoa pode parar ou falar por outra câmera: só o último pedido continua.
struct TalkTurn {
    struct Request: Equatable {
        fileprivate let number: Int
    }

    private var last = 0
    private var current: Request?
    private var sentStart = false

    mutating func begin() -> Request {
        last += 1
        let request = Request(number: last)
        current = request
        sentStart = false
        return request
    }

    func isCurrent(_ request: Request) -> Bool { current == request }

    /// O "Start" do pedido atual vai para a câmera.
    mutating func startSent() { sentStart = true }

    /// Encerra o pedido atual. Verdadeiro se a câmera já recebeu o "Start" e precisa do "Stop".
    mutating func end() -> Bool {
        defer {
            current = nil
            sentStart = false
        }
        return sentStart
    }
}
