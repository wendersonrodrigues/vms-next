import AppKit
import SwiftUI
import Testing
@testable import VMSNext

/// Contraste (WCAG) das cores do `Theme` usadas em texto, no tema claro e no escuro: no mínimo 4,5:1.
struct ThemeContrastTests {
    struct Pair: Sendable, CustomTestStringConvertible {
        let text: String
        let color: Color
        let back: String
        let backColor: Color
        let dark: Bool

        var testDescription: String { "\(text) sobre \(back), tema \(dark ? "escuro" : "claro")" }
    }

    static let pairs: [Pair] = [false, true].flatMap { dark -> [Pair] in
        let backs: [(String, Color)] = [("background", Theme.background), ("sidebar", Theme.sidebar),
                                        ("surface", Theme.surface), ("surfaceHigh", Theme.surfaceHigh),
                                        ("control", Theme.control)]
        let texts: [(String, Color)] = [("accent", Theme.accent), ("warning", Theme.warning), ("success", Theme.success)]
        let colored = texts.flatMap { text in
            backs.map { Pair(text: text.0, color: text.1, back: $0.0, backColor: $0.1, dark: dark) }
        }
        return colored + [
            Pair(text: "onSelection", color: Theme.onSelection, back: "selection", backColor: Theme.selection, dark: dark),
            Pair(text: "branco", color: .white, back: "accentFill", backColor: Theme.accentFill, dark: dark),
        ]
    }

    @Test(arguments: pairs)
    func textContrast(_ pair: Pair) throws {
        let appearance = try #require(NSAppearance(named: pair.dark ? .darkAqua : .aqua))
        var front: Double?
        var back: Double?
        appearance.performAsCurrentDrawingAppearance {
            front = Self.luminance(pair.color)
            back = Self.luminance(pair.backColor)
        }
        let a = try #require(front), b = try #require(back)
        let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        #expect(ratio >= 4.5, "\(pair.testDescription): \(String(format: "%.2f", ratio)):1")
    }

    /// Luminância relativa da WCAG; a cor é resolvida no tema que estiver em vigor.
    private static func luminance(_ color: Color) -> Double? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func linear(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
}
