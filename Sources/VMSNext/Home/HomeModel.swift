import Foundation

/// Dados da tela Início que são só dela: cidade e clima (os equipamentos ficam no DeviceMonitor).
@MainActor
final class HomeModel: ObservableObject {
    struct Weather {
        let city: String
        let temperature: Double
        let code: Int
        let isDay: Bool
    }

    @Published var city: String {
        didSet { UserDefaults.standard.set(city, forKey: "home.city") }
    }
    @Published private(set) var weather: Weather?
    @Published private(set) var weatherError: String?

    init() {
        city = UserDefaults.standard.string(forKey: "home.city") ?? ""
    }

    // MARK: - Clima (Open-Meteo, sem cadastro)

    func loadWeather() async {
        let name = city.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            weather = nil
            weatherError = nil
            return
        }
        weatherError = nil
        do {
            var search = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            search.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1"), .init(name: "language", value: Self.searchLanguage)]
            let (placeData, _) = try await URLSession.shared.data(from: search.url!)
            guard let place = (try JSONSerialization.jsonObject(with: placeData) as? [String: Any])?["results"] as? [[String: Any]],
                  let first = place.first, let lat = first["latitude"] as? Double, let lon = first["longitude"] as? Double else {
                weatherError = String(localized: "Cidade não encontrada.")
                return
            }
            var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            forecast.queryItems = [.init(name: "latitude", value: String(lat)), .init(name: "longitude", value: String(lon)),
                                   .init(name: "current", value: "temperature_2m,weather_code,is_day")]
            let (data, _) = try await URLSession.shared.data(from: forecast.url!)
            guard let current = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["current"] as? [String: Any],
                  let temperature = current["temperature_2m"] as? Double else {
                weatherError = String(localized: "Clima indisponível agora.")
                return
            }
            weather = Weather(city: first["name"] as? String ?? name, temperature: temperature,
                              code: current["weather_code"] as? Int ?? 0, isDay: (current["is_day"] as? Int ?? 1) == 1)
        } catch {
            weatherError = String(localized: "Sem internet para buscar o clima.")
        }
    }

    /// Idioma em que o app está aberto: os nomes das cidades vêm nele.
    private static var searchLanguage: String { String((Bundle.main.preferredLocalizations.first ?? "pt").prefix(2)) }

    /// Código WMO do clima → descrição e ícone.
    static func describe(_ weather: Weather) -> (text: String, icon: String) {
        switch weather.code {
        case 0: return (String(localized: "Céu limpo"), weather.isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1, 2: return (String(localized: "Parcialmente nublado"), weather.isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: return (String(localized: "Nublado"), "cloud.fill")
        case 45, 48: return (String(localized: "Neblina"), "cloud.fog.fill")
        case 51 ... 57: return (String(localized: "Garoa"), "cloud.drizzle.fill")
        case 61 ... 67, 80 ... 82: return (String(localized: "Chuva"), "cloud.rain.fill")
        case 71 ... 77, 85, 86: return (String(localized: "Neve"), "cloud.snow.fill")
        case 95 ... 99: return (String(localized: "Tempestade"), "cloud.bolt.rain.fill")
        default: return ("—", "thermometer.medium")
        }
    }
}
