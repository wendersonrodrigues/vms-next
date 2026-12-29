import AppKit
import SwiftUI

/// Aparência do app: seguir o macOS, sempre claro ou sempre escuro.
@MainActor
final class AppearanceSettings: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return String(localized: "Igual ao Mac")
            case .light: return String(localized: "Claro")
            case .dark: return String(localized: "Escuro")
            }
        }
    }

    static let shared = AppearanceSettings()

    @Published var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "appearance.mode")
            apply()
        }
    }

    private init() {
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: "appearance.mode") ?? "") ?? .system
    }

    func apply() {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Coluna de telas à esquerda, visível em todas elas: ícones de traço com o nome embaixo.
struct NavigationRail: View {
    static let width: CGFloat = 84

    @Binding var mode: ViewMode
    let unread: Int

    var body: some View {
        VStack(spacing: Space.xxs) {
            item(.home)
            item(.live)
            item(.recordings)
            item(.events, badge: unread)
            item(.devices)
            Spacer()
            Button(action: AppInfo.showAbout) {
                WordmarkLogo()
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.hover)
            .help("Sobre o VMS Next")
            .accessibilityLabel("Sobre o VMS Next")
            // Beta em laranja: versão de testes, ainda com erros conhecidos.
            if AppInfo.isBeta {
                Text("Beta")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.warning)
            }
        }
        .padding(.top, Space.s)
        .padding(.bottom, Space.xxxl)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
    }

    static let githubURL = URL(string: "https://github.com/wendersonrodrigues/vms-next")!

    private func item(_ target: ViewMode, badge: Int = 0) -> some View {
        let selected = mode == target
        let title = target.title
        return Button {
            mode = target
        } label: {
            VStack(spacing: Space.xs) {
                Image(systemName: target.symbol)
                    .font(.system(size: 20))
                    .frame(height: 24)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(badge > 99 ? "99+" : "\(badge)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, Space.xs)
                                .padding(.vertical, Space.xxs)
                                .background(Capsule().fill(Color.red))
                                .offset(x: 12, y: -6)
                        }
                    }
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 75, height: 56)
            .foregroundStyle(selected ? Theme.onSelection : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: Radius.control)
                    .fill(selected ? Theme.selection : .clear)
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(selected ? Theme.selectionLine : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.hover)
        .help(title)
        // VoiceOver: nome da tela, se está aberta e quantos alertas novos há.
        .accessibilityLabel(title)
        .accessibilityValue(badge == 0 ? "" : badge == 1 ? String(localized: "1 alerta novo") : String(localized: "\(badge) alertas novos"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
