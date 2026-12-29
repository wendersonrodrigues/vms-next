import SwiftUI

/// Medidas e regras da tela de Configurações.
enum SettingsLayout {
    static let sidebar: CGFloat = 236
    /// Largura máxima do conteúdo de uma categoria.
    static let content: CGFloat = 760

    /// Janela estreita: a lista de equipamentos se recolhe para as categorias caberem.
    static func squeezesList(windowWidth: CGFloat) -> Bool { windowWidth < 980 }

    /// A escolhida pela pessoa, ou a primeira quando o equipamento não a tem.
    static func current(_ chosen: SettingsCategory?, available: [SettingsCategory]) -> SettingsCategory? {
        chosen.flatMap { available.contains($0) ? $0 : nil } ?? available.first
    }

    /// Categoria a mostrar. `profile` nil = ainda lendo o equipamento: nil aqui é "esperar", só quando a
    /// escolhida pode não existir nele (abri-la ou abrir outra faria leituras à toa).
    static func shown(_ chosen: SettingsCategory?, in scope: [SettingsCategory],
                      profile: DeviceCapabilities.Profile?) -> SettingsCategory? {
        guard let profile else {
            if let chosen, scope.contains(chosen), chosen.dependsOnDevice { return nil }
            return current(chosen, available: scope)
        }
        return current(chosen, available: scope.filter { $0.isSupported(by: profile) })
    }
}

private struct SettingsSearchingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// O campo de busca de ajustes tem o foco: o rodapé tira o atalho Return do Salvar.
    var settingsSearching: Bool {
        get { self[SettingsSearchingKey.self] }
        set { self[SettingsSearchingKey.self] = newValue }
    }
}

/// Coluna à esquerda: equipamento, busca e categorias por grupo.
struct SettingsSidebar: View {
    let target: SettingsTarget
    /// As que o equipamento tem.
    let categories: [SettingsCategory]
    let current: SettingsCategory?
    @ObservedObject var state: SettingsPaneState
    let onSelect: (SettingsCategory) -> Void

    @FocusState private var focused: Bool

    /// Na ordem em que aparecem (por grupo).
    private var found: [SettingsCategory] {
        let found = SettingsSearch.find(state.query, in: categories)
        return SettingsGroup.allCases.flatMap { group in found.filter { $0.group == group } }
    }

    var body: some View {
        let found = found
        VStack(alignment: .leading, spacing: 0) {
            // Sempre à vista: qual equipamento está sendo configurado.
            HStack(spacing: Space.s) {
                Image(systemName: target.icon).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text(target.kindLabel).font(.caption).foregroundStyle(.secondary)
                    Text(target.title).font(.headline).lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, Space.m)
            .padding(.top, Space.m)

            HStack(spacing: Space.xs) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Buscar ajuste", text: $state.query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        // Return: abre o primeiro resultado. Sem busca ou sem resultado, não faz nada.
                        if !state.query.trimmingCharacters(in: .whitespaces).isEmpty, let first = found.first {
                            onSelect(first)
                        }
                    }
                    .onExitCommand { state.query = "" }
            }
            .padding(Space.s)
            .background(RoundedRectangle(cornerRadius: Radius.small).fill(Theme.surfaceHigh))
            .padding(Space.s)

            if found.isEmpty {
                Text("Nenhum ajuste com “\(state.query)”")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.m)
                Spacer()
            } else {
                list(found)
            }
        }
        .onChange(of: focused) { _, focused in state.searching = focused }
        .onDisappear { state.searching = false }
    }

    private func list(_ found: [SettingsCategory]) -> some View {
        List(selection: Binding(get: { current }, set: { if let new = $0 { onSelect(new) } })) {
            ForEach(SettingsGroup.allCases, id: \.self) { group in
                let items = found.filter { $0.group == group }
                if !items.isEmpty {
                    Section(LocalizedStringKey(group.rawValue)) {
                        ForEach(items) { item in
                            Label {
                                Text(item.title)
                            } icon: {
                                Image(systemName: item.icon).foregroundStyle(.secondary)
                            }
                            .help(item.subtitle)
                            .tag(item)
                            .rowSelection(item == current)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }
}
