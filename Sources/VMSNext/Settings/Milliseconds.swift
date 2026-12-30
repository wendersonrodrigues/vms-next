import Foundation

/// Tempo do obturador: o equipamento guarda microssegundos (inteiro), a tela mostra milissegundos.
/// Só contas com inteiros, para ler e gravar o mesmo valor.
enum Milliseconds {
    /// Sempre com três casas: 36667 → "36,667"; 100 → "0,100".
    static func text(_ micro: Int, locale: Locale) -> String {
        let value = micro.magnitude
        let fraction = String(value % 1000 + 1000).dropFirst()
        return "\(micro < 0 ? "-" : "")\(value / 1000)\(locale.decimalSeparator ?? ",")\(fraction)"
    }

    /// Aceita vírgula ou ponto em qualquer idioma. Além da terceira casa, arredonda. Vazio e negativo = nil.
    static func micro(_ text: String) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces)
            .split(omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == "." })
        guard parts.count <= 2, parts.contains(where: { !$0.isEmpty }),
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let decimals = parts.count == 2 ? String(parts[1]) : ""
        let digits = decimals + "0000"
        var fraction = Int(digits.prefix(3)) ?? 0
        if digits.dropFirst(3).first.map({ $0 >= "5" }) == true { fraction += 1 }
        // Número grande demais vira o máximo, para o limite da faixa valer.
        let whole = parts[0].isEmpty ? 0 : Int(parts[0]) ?? Int.max
        let (scaled, overflow) = whole.multipliedReportingOverflow(by: 1000)
        return overflow || scaled > Int.max - fraction ? Int.max : scaled + fraction
    }
}
