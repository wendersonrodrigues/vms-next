import SwiftUI

/// Faixa do Início: saudação e data, clima e, à direita, a conexão dos equipamentos e o app.
struct HomeBanner: View {
    @ObservedObject var model: HomeModel
    let online: Int
    let total: Int
    let checking: Bool

    @StateObject private var city = CityField()
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var scheme
    /// Texto sobre a imagem: branco na da noite, azul bem escuro na do dia.
    private var ink: Color { scheme == .dark ? .white : Theme.bannerInk }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.xl) {
                greeting
                divider
                weather
                Spacer(minLength: 0)
                about(.trailing)
            }
            // Janela estreita: a conexão e o app descem para a linha de baixo.
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.l) {
                    greeting
                    divider
                    weather
                }
                about(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.l)
        .frame(maxWidth: .infinity, minHeight: 120)
        .background { background }
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
    }

    private var greeting: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(HomeRules.greeting(hour: calendar.component(.hour, from: context.date)))
                    .font(.system(size: 20, weight: .semibold))
                Text(context.date.formatted(Date.FormatStyle(date: .complete, time: .omitted,
                                                             capitalizationContext: .beginningOfSentence)))
                    .foregroundStyle(ink.opacity(0.88))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }

    private var divider: some View {
        Rectangle().fill(ink.opacity(0.22)).frame(width: 1, height: 60)
    }

    /// A casa à noite ou, no tema claro, de dia (geradas no Magnific), com um véu para o texto.
    private var background: some View {
        ZStack {
            if let image = scheme == .dark ? Self.night : Self.day {
                Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }
                if scheme == .dark {
                    Color.black.opacity(0.65)
                } else {
                    LinearGradient(colors: [.white.opacity(0.25), .white.opacity(0.8)], startPoint: .center, endPoint: .trailing)
                }
            } else {
                if scheme == .dark { Theme.accentGradient } else { Theme.selection }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private static let night = picture("banner")
    private static let day = picture("banner-light")

    private static func picture(_ name: String) -> NSImage? {
        Bundle.main.resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent("Previews/\(name).jpg")) }
    }

    // MARK: - Clima

    private var weather: some View {
        HStack(spacing: Space.m) {
            if let weather = model.weather {
                let info = HomeModel.describe(weather)
                // As nuvens coloridas do sistema são brancas: somem na imagem clara.
                Image(systemName: info.icon)
                    .symbolRenderingMode(scheme == .dark ? .multicolor : .hierarchical)
                    .foregroundStyle(scheme == .dark ? ink : Theme.accent)
                    .font(.system(size: 28))
                    .accessibilityHidden(true)
                Text("\(Int(weather.temperature.rounded()))°C").font(.system(size: 30, weight: .semibold))
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(info.text)
                    HStack(spacing: Space.xs) {
                        // Com erro depois de um clima já lido, o motivo toma o lugar da cidade.
                        Text(model.weatherError ?? weather.city)
                        cityButton
                    }
                }
            } else if model.city.isEmpty {
                Button("Escolher a cidade") { openCity() }
            } else {
                Text(model.weatherError ?? model.city)
                cityButton
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .popover(isPresented: $city.editing, arrowEdge: .bottom) { cityForm.appControls() }
    }

    private var cityButton: some View {
        Button(action: openCity) {
            Image(systemName: "gearshape").frame(width: 24, height: 24)
        }
        .buttonStyle(.hover)
        .help("Escolher a cidade")
        .accessibilityLabel("Escolher a cidade")
    }

    private var cityForm: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextField("Sua cidade", text: $city.text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveCity)
            Button("Usar esta cidade", action: saveCity)
        }
        .padding(Space.m)
        .frame(width: 240)
        // A faixa tem cor própria; o balão volta à cor de texto normal.
        .foregroundStyle(Color.primary)
    }

    private func openCity() {
        city.text = model.city
        city.editing = true
    }

    private func saveCity() {
        model.city = city.text
        city.editing = false
        Task { await model.loadWeather() }
    }

    // MARK: - Conexão e app

    private func about(_ alignment: HorizontalAlignment) -> some View {
        let summary = HomeRules.connection(online: online, total: total, checking: checking)
        return VStack(alignment: alignment, spacing: Space.xxs) {
            HStack(spacing: Space.s) {
                Circle()
                    .fill(checking || total == 0 ? Color.gray : (online == total ? Color.green : Color.orange))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(summary.title).font(.system(size: 14, weight: .semibold))
            }
            if !summary.detail.isEmpty { Text(summary.detail) }
            HStack(spacing: Space.xs) {
                Text("VMS Next \(AppInfo.version), criado por Wenderson Rodrigues")
                Text(verbatim: "·").accessibilityHidden(true)
                Link("GitHub", destination: NavigationRail.githubURL)
                    // Link é um botão por dentro: sem isto ganha o fundo dos botões do app.
                    .buttonStyle(.plain)
                    .foregroundStyle(ink)
                    .underline()
            }
            Text("Código aberto, na sua rede, sem nuvem")
        }
        .font(.caption)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .layoutPriority(1)
    }
}

final class CityField: ObservableObject {
    @Published var text = ""
    @Published var editing = false
}
